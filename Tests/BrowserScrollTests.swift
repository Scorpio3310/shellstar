import Foundation

// What a scroll's reply leaves out, and says that it does: a text longer than a reply, what scrolls by itself, and what no person sees.
extension Tests {
    private static let scrollStyle = "<style>body{margin:0;font:18px/1.6 -apple-system;width:600px} p{margin:0 0 40px}</style>"
    private static func scrollNumbers(_ text: String, _ word: String = "number") -> [Int] {
        text.components(separatedBy: word).dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
    }

    /// A paragraph longer than a reply goes on in the next one, by lines where it has some: a text file and a log are one <pre>.
    static func scrollPieces(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        let line = { (n: Int) in "at \(1000 + n) the keeper wrote number\(n)" }
        let log = (0 ..< 400).map(line)
        bench.server.put("/log", title: "Log", scrollStyle + "<h1>Log</h1><pre id=log style=\"font:14px/1.4 Menlo\">" + log.joined(separator: "\n") + "</pre><p>And after it.</p>")
        bench.server.put("/code", title: "Code", scrollStyle + "<h1>Code</h1><pre style=\"font:14px/1.4 Menlo\"><code>"
            + log.map { "<span>" + $0.replacingOccurrences(of: " keeper ", with: "</span> <b>keeper</b> <span>") + "</span>\n" }.joined() + "</code></pre><p>And after it.</p>")
        for (path, goal) in [("/log", "end"), ("/log", nil), ("/code", "end")] as [(String, String?)] {
            await bench.open(path)
            var lines: [String] = [], calls = 0, text = "", longest = 0
            repeat {
                text = await bench.send(.scroll, BrowserArguments(to: goal)).text
                lines += text.components(separatedBy: "\n").filter { $0.contains("the keeper wrote") }
                longest = max(longest, text.count)
                calls += 1
            } while (text.contains("to go on") || goal == nil && !text.contains("bottom of the page") && !text.contains("at its end")) && calls < 60
            check(lines == log && text.contains("And after it."), "\(path), \(goal ?? "a screen at a time"): a text longer than a reply is given to its end, line by line, each once: \(calls) calls, \(lines.count) lines, missing \(Set(0 ..< 400).subtracting(scrollNumbers(lines.joined(separator: "\n"))).sorted().prefix(5)) \(text.prefix(200))")
            check(longest < BrowserHub.readBudget + 700, "A reply keeps to its ceiling: \(longest)")
        }
        // The page did not move for that, and nothing says that it could not.
        await bench.open("/log")
        var reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        check(reply.text.hasPrefix("There is more in view than one reply takes, so it did not scroll yet: scroll again with to: end to go on."), "It says why it did not scroll: \(reply.text.prefix(200))")
        // To words in it: scrolled until they are in view, and what is in view of it.
        reply = await bench.send(.scroll, BrowserArguments(to: "number350"))
        let near = scrollNumbers(reply.text.components(separatedBy: "Came into view:").last ?? "")
        check(reply.ok && reply.text.contains("and the text \"number350\" is in view") && near.contains(350) && near.count < 100 && near == Array((near.first ?? 0) ..< (near.first ?? 0) + near.count),
              "To words far down in it: \(near.first ?? -1) to \(near.last ?? -1), \(reply.text.prefix(200))")
        if let tab = bench.hub.tabs[bench.chat.id] {
            let place = await engineValue(tab, "(() => { const p = document.getElementById('log'), h = p.getBoundingClientRect(); const y = h.top + h.height * 350.5 / 400; return (y > 0 && y < innerHeight) + ' ' + y })()")
            check(place.hasPrefix("true"), "And they are: \(place)")
            // A log that grows gives what is new.
            var calls = 0
            repeat { reply = await bench.send(.scroll, BrowserArguments(to: "top")); calls += 1 } while reply.text.contains("to go on") && calls < 9
            repeat { reply = await bench.send(.scroll, BrowserArguments(to: "end")); calls += 1 } while reply.text.contains("to go on") && calls < 20
            _ = await engineValue(tab, "document.getElementById('log').firstChild.appendData('\\nat 1400 the keeper wrote number400')")
            reply = await bench.send(.scroll, BrowserArguments(to: "end"))
            check(scrollNumbers(reply.text) == [400], "Of a log that grew, the new line alone: \(scrollNumbers(reply.text).prefix(5)) \(reply.text.prefix(300))")
        }
        // Without lines it goes on by words.
        bench.server.put("/words", title: "Words", scrollStyle + "<h1>Words</h1><p>First one.</p><p>" + (1 ... 2000).map { "number\($0)" }.joined(separator: " ") + "</p><p>Last one.</p>")
        await bench.open("/words")
        var all: [Int] = [], calls = 0
        repeat { reply = await bench.send(.scroll, BrowserArguments(to: "end")); all += scrollNumbers(reply.text); calls += 1 } while reply.text.contains("to go on") && calls < 12
        check(all == Array(1 ... 2000) && reply.text.contains("Last one."), "A paragraph without lines, by words: \(calls) calls, \(all.count)")
    }

    /// The end of the page is not the end of what scrolls by itself in it: the reply names each such part with the way to the rest.
    static func scrollFrames(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        func paragraphs(_ word: String, _ count: Int) -> String { (1 ... count).map { "<p>What the keeper of the harbour wrote down that day, on two lines or so and in his own words, which end with \(word)\($0).</p>" }.joined() }
        bench.server.put("/inner", title: "Inner", scrollStyle + paragraphs("inner", 30))
        bench.server.put("/outer", title: "Outer", scrollStyle + "<h1>Outer</h1>" + paragraphs("number", 12) + "<iframe id=f src=/inner width=560 height=300></iframe>" + paragraphs("later", 24))
        await bench.open("/outer")
        guard let tab = bench.hub.tabs[bench.chat.id] else { return check(false, "The page is open") }
        var reply = await bench.send(.scroll, BrowserArguments(to: "end")), seen = scrollNumbers(reply.text, "inner")
        let ref = reply.text.components(separatedBy: "A frame of the page, ").dropFirst().first.map { String($0.prefix { $0 != "," }) } ?? "none"
        check(reply.text.contains("This is the bottom of the page. A frame of the page, \(ref), scrolls by itself and has more below: scroll with ref: \(ref) and to: end for that.") && !seen.isEmpty && seen.count < 30,
              "At the end of the page it says that a frame has more: \(seen) \(reply.text.prefix(300))")
        check(scrollNumbers(reply.text) == Array(1 ... 12) && scrollNumbers(reply.text, "later") == Array(1 ... 24), "And the page's own text is whole: \(scrollNumbers(reply.text)) \(scrollNumbers(reply.text, "later"))")
        let stood = await engineValue(tab, "document.getElementById('f').contentWindow.scrollY")
        check(stood == "0", "The scroll of the page moved nothing in the frame: \(stood)")
        // The frame is far out of view by now.
        reply = await bench.send(.scroll, BrowserArguments(ref: ref, to: "end"))
        seen += scrollNumbers(reply.text, "inner")
        check(reply.ok && seen == Array(1 ... 30) && reply.text.contains("That is its end."), "And the way it names leads through all of it: \(seen) \(reply.text.prefix(300))")
        reply = await bench.send(.scroll, BrowserArguments(to: "top"))
        check(!reply.text.contains("scrolls by itself"), "It is said once: \(reply.text.prefix(300))")
        // In a second tab its ref is that tab's.
        _ = await bench.send(.tabs, BrowserArguments(url: bench.server.url("/outer").absoluteString, action: "new"))
        reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        check(reply.text.contains("A frame of the page, t2:e") && reply.text.contains("scroll with ref: t2:e"), "In another tab the ref has its name: \(reply.text.prefix(300))")
        // A page that is one frame, and one that scrolls nothing.
        bench.server.put("/all", title: "All", "<style>body{margin:0;overflow:hidden}iframe{border:0;width:100vw;height:100vh}</style><iframe src=/inner></iframe>")
        await bench.open("/all")
        (seen, reply) = ([], await bench.send(.scroll, BrowserArguments(to: "end")))
        seen = scrollNumbers(reply.text, "inner")
        check(seen == Array(1 ... 30) && !reply.text.contains("scrolls by itself"), "A page that is all one frame is scrolled in the frame: \(seen) \(reply.text.prefix(300))")
        bench.server.put("/part", title: "Part", scrollStyle + "<h1>Part</h1>" + paragraphs("number", 12) + "<div style=\"height:260px;overflow:auto\">" + paragraphs("inner", 30) + "</div>"
            + "<iframe src=/inner scrolling=no width=560 height=300></iframe>" + paragraphs("later", 3))
        await bench.open("/part")
        reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        let part = reply.text.components(separatedBy: "A part of the page, ").dropFirst().first.map { String($0.prefix { $0 != "," }) } ?? "none"
        check(reply.text.contains("\(part), scrolls by itself and has more below") && !reply.text.contains("A frame of the page"), "So does a part that is no frame, and a frame that can't be scrolled is not offered: \(reply.text.prefix(300))")
        reply = await bench.send(.scroll, BrowserArguments(ref: part, to: "end"))
        check(reply.text.contains("inner30.") && reply.text.contains("That is its end."), "And its ref leads to its end: \(reply.text.prefix(300))")
    }

    /// What was read for a reply that did not go out, as the person took over, comes first in the next one: with the page at rest, and
    /// with one that was waiting for more.
    static func scrollOwed(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        func paragraph(_ n: Int) -> String { "<p>What the keeper of the harbour wrote down that day, on two lines or so and in his own words, which end with number\(n).</p>" }
        bench.server.put("/still", title: "Still", scrollStyle + "<h1>Still</h1>" + (1 ... 120).map(paragraph).joined())
        bench.server.put("/slow", .init(type: "application/json", body: "{}", delay: 1.6))
        bench.server.put("/waits", title: "Waits", scrollStyle + "<h1>Waits</h1><div id=feed>" + (1 ... 20).map(paragraph).joined() + "</div><div id=foot style=\"height:30px\">Loading</div><script>"
            + "let n = 20, busy = false; new IntersectionObserver(async seen => { if (!seen[0].isIntersecting || busy || n >= 40) return; busy = true; await fetch('/slow'); busy = false;"
            + " for (let i = 0; i < 20; i++) { n++; feed.insertAdjacentHTML('beforeend', '<p>What the keeper of the harbour wrote down that day, on two lines or so and in his own words, which end with number' + n + '.</p>') } }).observe(foot)</script>")
        for (path, count, pauses) in [("/still", 120, [700, 450, 300]), ("/waits", 40, [1500, 1000, 600, 300])] {
            // While it is still at it: how far it has come by then differs from Mac to Mac.
            var lost = BrowserReply(id: 0, ok: true, text: "")
            for pause in pauses where lost.ok {
                await bench.open(path)
                let running = Task { await bench.send(.scroll, BrowserArguments(to: "end")) }
                try await Task.sleep(for: .milliseconds(pause))
                bench.hub.takeOver(bench.chat.id)
                lost = await running.value
                bench.hub.handBack(bench.chat.id)
            }
            var all: [Int] = [], calls = 0, first = "", reply = BrowserReply(id: 0, ok: false, text: "")
            repeat {
                reply = await bench.send(.scroll, BrowserArguments(to: "end"))
                if calls == 0 { first = reply.text }
                all += scrollNumbers(reply.text)
                calls += 1
                // On a Mac that hardly gets to draw, the page begins to load only a while after its foot came into view.
                if all.count < count { try await Task.sleep(for: .milliseconds(200)) }
            } while all.count < count && calls < 20
            check(!lost.ok && all == Array(1 ... count) && first.contains("What the scroll before had read, which you did not get, comes first."),
                  "\(path): after Take Over and Hand Back the next replies have all of it, once and in order: \(calls) calls, \(all.count), missing \(Set(1 ... count).subtracting(all).sorted().prefix(8)) \(first.prefix(260))")
            reply = await bench.send(.scroll, BrowserArguments(to: "top"))
            check(scrollNumbers(reply.text).isEmpty && !reply.text.contains("which you did not get"), "\(path): and nothing twice on the way up: \(scrollNumbers(reply.text).prefix(5)) \(reply.text.prefix(200))")
        }
    }

    /// A page that snaps to its sections goes further than it was asked to, or back, and has an end all the same.
    static func scrollSnaps(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        for height in [100, 160] {
            bench.server.put("/snap", title: "Snap", "<style>html{scroll-snap-type:y mandatory}body{margin:0;font:18px/1.6 -apple-system}section{height:\(height)vh;scroll-snap-align:start;position:relative}section p:last-child{position:absolute;bottom:0}</style>"
                + (1 ... 8).map { "<section><p>What the keeper of the harbour wrote down that day, on two lines or so and in his own words, which end with number\($0).</p><p>What stands at the foot of it, on two lines or so and in his own words as well, which end with foot\($0).</p></section>" }.joined())
            await bench.open("/snap")
            var text = "", all: [Int] = [], feet: [Int] = [], calls = 0, passed = false
            repeat {
                text = await bench.send(.scroll, BrowserArguments(to: "end")).text
                all += scrollNumbers(text)
                feet += scrollNumbers(text, "foot")
                passed = passed || text.contains("moved on by itself")
                calls += 1
            } while !text.contains("bottom of the page") && !text.contains("at its end") && calls < 6
            check(all == Array(1 ... 8) && feet == Array(1 ... 8) && calls < 4 && !passed, "Sections of \(height)% of the window are read to the end, without a gap: \(calls) calls, \(all), \(feet), passed \(passed): \(text.prefix(200))")
        }
    }

    /// What the person reads of a scroll says how far it got, in the pane as in the chat.
    static func scrollWords(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/words", title: "Words", scrollStyle + "<h1>Words</h1>" + (1 ... 120).map { "<p>What the keeper of the harbour wrote down that day, on two lines or so and in his own words, which end with number\($0).</p>" }.joined())
        await bench.open("/words")
        var steps: [String] = [], calls = 0, text = ""
        repeat {
            text = await bench.send(.scroll, BrowserArguments(to: "end")).text
            steps.append(bench.steps.last ?? "-")
            calls += 1
        } while text.contains("to go on") && calls < 9
        check(calls > 1 && steps.dropLast().allSatisfy { $0 == "Scrolled down, on the way to the end" } && steps.last == "Scrolled to the end", "On the way to the end, and at it: \(steps)")
        _ = await bench.send(.scroll, BrowserArguments(direction: "up", to: "number40."))
        let found = bench.steps.last ?? "-"
        _ = await bench.send(.scroll, BrowserArguments(to: "how to go on"))
        let missed = bench.steps.last ?? "-"
        check(found == "Scrolled to \"number40.\"" && missed == "Scrolled down, \"how to go on\" did not show", "A text that was found, and one that is not there: \(found), \(missed)")
        check(BrowserHub.reached("top", "Tab t2.\nScrolled up 3 screens. This is the top of the page.\nCame into view:\nSign in to go on", named: "") == "to the top"
              && BrowserHub.reached("to go on", "Scrolled down 2 screens, and the text \"to go on\" is in view.", named: "“to go on”") == "to “to go on”", "The page's words and the goal's own do not count")
    }

    /// A step that the person stops is said to be stopped, and not to have failed.
    static func scrollStopped(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/quiet", title: "Quiet", "<h1>Quiet</h1><p>Nothing goes on here.</p>")
        await bench.open("/quiet")
        for request in [BrowserArguments(text: "never to come", timeout: 20), BrowserArguments(timeout: 20)] {
            let running = Task { await bench.send(.wait, request) }
            try await Task.sleep(for: .milliseconds(300))
            running.cancel()
            let reply = await running.value, last = bench.hub.steps[bench.chat.id]?.last
            check(!reply.ok && last?.summary == "Stopped" && last?.ok == true, "A wait that was stopped: \(last?.summary ?? "-"), \(last?.ok ?? false) \(reply.text)")
        }
        _ = await bench.send(.wait, BrowserArguments(text: "never to come", timeout: 0.4))
        let late = bench.hub.steps[bench.chat.id]?.last
        check(late?.summary == "Gave up waiting" && late?.ok == false, "One that came to its end is as before: \(late?.summary ?? "-")")
    }

    /// A tab that closes while its page still moves: on macOS 26 WebKit took the app down with it, within the first few.
    static func scrollCloses(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/moves", title: "Moves", "<style>html{scroll-snap-type:y mandatory}body{margin:0}section{height:100vh;scroll-snap-align:start}</style>" + (1 ... 8).map { "<section>Section \($0)</section>" }.joined())
        for round in 0 ..< 24 {
            await bench.open("/moves")
            await bench.hub.tabs[bench.chat.id]?.scroll(by: CGVector(dx: 0, dy: 680))
            try await Task.sleep(for: .milliseconds(round % 8 * 30))
            bench.hub.close(bench.chat.id)
        }
        try await Task.sleep(for: .milliseconds(2500))
        check(true, "Tabs that close while their page still moves are let go of in peace")
    }

    /// What no person sees on the page: a scroll leaves it out and says so once, the page's text and list have it marked.
    static func scrollUnseen(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        let hidden = [
            ("opacity", "opacity:0"), ("left", "position:absolute;left:-9999px"), ("above", "position:absolute;top:-9999px"), ("inset", "clip-path:inset(100%)"), ("circle", "clip-path:circle(0)"),
            ("polygon", "clip-path:polygon(0 0, 0 0, 0 0)"), ("clip", "position:absolute;clip:rect(0,0,0,0)"), ("indent", "text-indent:-9999px;overflow:hidden"), ("replaced", "text-indent:100%;white-space:nowrap;overflow:hidden"),
            ("size", "font-size:0"), ("clear", "color:transparent"), ("drawer", "position:fixed;right:0;top:0;width:300px;transform:translateX(100%)"), ("scale", "transform:scale(0)"), ("margin", "margin-left:-9999px;width:300px"),
            ("spinning", "opacity:0;animation:turn 1s infinite"),
        ]
        let shown = [
            ("plain", "color:black"), ("half", "opacity:.5"), ("moved", "position:relative;left:12px;top:2px"), ("whole", "clip-path:inset(0 round 4px)"), ("indented", "text-indent:2em"),
            ("gradient", "background:linear-gradient(red,blue);-webkit-background-clip:text;color:transparent"), ("shift", "transform:translateY(4px)"), ("round", "clip-path:circle(90%)"),
        ]
        func block(_ some: [(String, String)], _ word: String) -> String { some.map { "<div style=\"\($0.1)\">The \(word) \($0.0) words</div>" }.joined() }
        bench.server.put("/unseen", title: "Unseen", """
            <style>body{margin:0;font:18px/1.6 -apple-system;width:600px;overflow-x:hidden} #deck{overflow:hidden;width:600px} #track{display:flex;transform:translateX(-100%)} #track div{flex:0 0 100%}
            @keyframes turn { to { transform: rotate(1turn) } } @keyframes in { from { opacity: 0 } to { opacity: 1 } } #fade{animation:in 60s linear} .none{font-size:0} .none b{font-size:16px}</style>
            <h1>Unseen</h1><div style="height:1500px">Room</div>\(block(hidden, "hidden"))\(block(shown, "shown"))
            <div id=deck><div id=track><div>The hidden slide words</div><div>The shown slide words</div></div></div>
            <div id=fade>The shown fading words</div><div class=none><b>The shown inner words</b></div>
            <p>Price <span style="opacity:0">for you only</span> 10 €</p><h2 id=split>\("Hello".map { "<span style=\"opacity:0\">\($0)</span>" }.joined())</h2><div style="height:600px">More room</div>
            <button onclick="late.style.opacity = 1">Show</button><p id=late style="opacity:0">Saved at last</p>
            """)
        func names(_ text: String, _ word: String) -> [String] {
            text.components(separatedBy: "\n").filter { $0.contains("The \(word) ") }.map { $0.components(separatedBy: "The \(word) ")[1].components(separatedBy: " ")[0] }
        }
        let all = shown.map(\.0) + ["slide", "fading", "inner"], none = hidden.map(\.0) + ["slide"]
        let opened = await bench.open("/unseen")
        var reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        check(names(reply.text, "hidden").isEmpty && !reply.text.contains("for you only") && !reply.text.contains("Hello") && !reply.text.contains("Saved at last"), "A scroll leaves out what no person sees: \(names(reply.text, "hidden"))")
        check(Set(names(reply.text, "shown")) == Set(all), "And nothing that they see: missing \(Set(all).subtracting(names(reply.text, "shown")).sorted())")
        check(reply.text.contains("Text that can't be seen on the page is left out here: browser_text has it, marked as not visible."), "It says so: \(reply.text.prefix(400))")
        reply = await bench.send(.scroll, BrowserArguments(to: "top"))
        check(!reply.text.contains("can't be seen"), "Once: \(reply.text.prefix(300))")
        reply = await bench.send(.text)
        for (what, text) in [("the page's text", reply.text), ("the page's list", opened)] {
            let lines = text.components(separatedBy: "\n"), marked = lines.filter { $0.hasPrefix("[not visible] ") }.joined(separator: "\n")
            check(Set(names(marked, "hidden")) == Set(none) && names(text, "hidden").count == none.count, "In \(what) it is marked: not \(Set(none).subtracting(names(marked, "hidden")).sorted())")
            check(names(marked, "shown").isEmpty && Set(names(text, "shown")) == Set(all), "And there what they see is not: \(names(marked, "shown")), missing \(Set(all).subtracting(names(text, "shown")).sorted())")
            check(lines.contains("Price [not visible: for you only] 10 €"), "A part of a line in its place, in \(what): \(lines.filter { $0.contains("Price") })")
            check(lines.contains { $0.hasSuffix("[not visible] Hello") }, "Letters that wait to fade in are one word, in \(what): \(lines.filter { $0.contains("[not visible") }.suffix(3))")
        }
        // What fades in is new then, and what nobody saw did not go.
        reply = await bench.send(.click, BrowserArguments(ref: "Show"))
        check(reply.text.contains("New text: Saved at last") && !reply.text.contains("[not visible"), "What a click makes visible is new: \(reply.text.prefix(300))")
        // An application whose main part is laid over the window and scrolls in it: what is further down there can be scrolled to.
        bench.server.put("/laid", title: "Laid", "<style>body{margin:0}main{position:fixed;inset:0;overflow:auto;font:18px/1.6 -apple-system}</style><main><h1>Laid</h1><div style=\"height:3000px\">Room</div>\(block(shown, "shown"))</main>")
        await bench.open("/laid")
        reply = await bench.send(.text)
        check(!reply.text.contains("[not visible") && names(reply.text, "shown").count == shown.count, "What a part over the window has further down is there to be seen: \(reply.text.prefix(300))")
        await bench.open("/unseen")
        // Slides that fade by themselves make no other page of it: a button that does nothing is counted all the same.
        check(BrowserHub.unmarked("## [not visible] Hello") == "## Hello" && BrowserHub.unmarked("Price [not visible: for you] 10 [not visible: only] €") == "Price for you 10 only €", "A line without its marks")
        bench.server.put("/slides", title: "Slides", "<p id=a>First slide</p><p id=b style=\"opacity:0\">Second slide</p><button>Dead</button>")
        await bench.open("/slides")
        for round in 0 ..< 3 {
            reply = await bench.send(.click, BrowserArguments(ref: "Dead"))
            _ = try? await bench.hub.tabs[bench.chat.id]?.evaluate("a.style.opacity = \(round % 2); b.style.opacity = \(1 - round % 2)", in: .page)
        }
        check(reply.text.contains("This same click changed nothing 3 times in a row."), "A dead button beside slides that fade is counted: \(reply.text.prefix(500))")
        await bench.open("/unseen")
        // Waiting for a text goes by the page, as before.
        guard let tab = bench.hub.tabs[bench.chat.id] else { return check(false, "The page is open") }
        check((try? await PageScripts.contains(tab, text: "for you only")) == true, "What is waited for is looked for in all of it")
    }

    /// What a scroll goes past, or can't read, is said: several screens in one go, a dialog in front, a frame of another site. And a
    /// row that is used again for another is given whole.
    static func scrollGaps(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        func paragraph(_ n: Int) -> String { "<p>What the keeper of the harbour wrote down that day, on two lines or so and in his own words, which end with number\(n).</p>" }
        // Three screens in one go.
        bench.server.put("/still", title: "Still", scrollStyle + "<h1>Still</h1>" + (1 ... 60).map(paragraph).joined())
        await bench.open("/still")
        var reply = await bench.send(.scroll, BrowserArguments(amount: 3)), all = scrollNumbers(reply.text), calls = 0
        check(reply.text.contains("It went past text that is not here: scroll up for it, by 1 screen at a time.") && Set(1 ... (all.max() ?? 1)).subtracting(all).count > 3,
              "A scroll by three screens says that it went past text: \(all) \(reply.text.prefix(300))")
        repeat { reply = await bench.send(.scroll, BrowserArguments(direction: "up")); all += scrollNumbers(reply.text); calls += 1 } while !reply.text.contains("top of the page") && !reply.text.contains("at its beginning") && calls < 12
        check(all.sorted() == Array(1 ... (all.max() ?? 1)), "And the way it names brings it: \(all.sorted())")
        reply = await bench.send(.scroll, BrowserArguments(amount: 2))
        check(!reply.text.contains("went past text"), "Not where all of it was given before: \(reply.text.prefix(300))")

        // A dialog in front of the page.
        bench.server.put("/dialog", title: "Dialog", scrollStyle + "<h1>Dialog</h1><dialog id=d><p>Sign up first</p><button onclick=\"d.close()\">Not now</button></dialog>" + (1 ... 40).map(paragraph).joined() + "<script>d.showModal()</script>")
        await bench.open("/dialog")
        reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        check(scrollNumbers(reply.text).isEmpty && reply.text.firstMatch(of: /A dialog, e\d+, is open in front of the page, and what the page says behind it was not read: close it first\./) != nil, "A dialog in front is named: \(reply.text.prefix(400))")
        _ = await bench.send(.click, BrowserArguments(ref: "Not now"))
        reply = await bench.send(.scroll, BrowserArguments(to: "top"))
        check(scrollNumbers(reply.text).sorted() == Array(1 ... 40) && !reply.text.contains("A dialog, "), "With it closed the page is read: \(scrollNumbers(reply.text).count) \(reply.text.prefix(300))")

        // A frame that can't be read.
        bench.server.put("/foreign", title: "Foreign", "<p>Foreign words</p>")
        bench.server.put("/holds", title: "Holds", scrollStyle + "<h1>Holds</h1>" + (1 ... 20).map(paragraph).joined() + "<iframe sandbox src=/foreign width=500 height=200></iframe><iframe sandbox src=/foreign?tiny width=1 height=1></iframe>" + (21 ... 30).map(paragraph).joined())
        await bench.open("/holds")
        reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        let came = reply.text.components(separatedBy: "Came into view:").last ?? ""
        check(came.components(separatedBy: "/foreign: not readable]").count == 2 && !came.contains("tiny") && scrollNumbers(came) == Array(1 ... 30), "A frame of another site is named where it comes into view, once: \(came.components(separatedBy: "\n").filter { $0.contains("[frame") })")

        // Rows that are used again. By their text alone, as React and Angular do, and by a new one, as Vue does.
        func state(_ n: Int) -> String { ["Pending", "Shipped"][n % 2] }
        func pairs(_ text: String) -> [Int: String] {
            let lines = text.components(separatedBy: "\n")
            return Dictionary(lines.indices.dropLast().compactMap { at in lines[at].hasPrefix("Order ") ? Int(lines[at].dropFirst(6)).map { ($0, lines[at + 1]) } : nil }, uniquingKeysWith: { $1 })
        }
        for (way, put) in [("the same text", "e.firstChild.data = s"), ("a new text", "e.textContent = s")] {
            bench.server.put("/next", title: "Next", scrollStyle + "<h1>Next</h1><button onclick=\"next()\">Next page</button><div id=rows>" + (1 ... 16).map { "<div style=\"display:flex;gap:20px;height:44px\"><div>Order \($0)</div><div>\(state($0))</div></div>" }.joined() + "</div><div style=\"height:1200px\"></div><script>"
                + "let first = 1; const next = () => { first += 16; [...rows.children].forEach((r, i) => { const e = r.firstChild, s = 'Order ' + (first + i); \(put) }) }</script>")
            await bench.open("/next")
            _ = await bench.send(.scroll, BrowserArguments(to: "end"))
            _ = await bench.send(.scroll, BrowserArguments(to: "top"))
            _ = await bench.send(.click, BrowserArguments(ref: "Next page"))
            var got = pairs(await bench.send(.scroll, BrowserArguments(to: "end")).text)
            check(got == Dictionary(uniqueKeysWithValues: (17 ... 32).map { ($0, state($0)) }), "The next page in the same rows is given row by row, with \(way): \(got.sorted { $0.key < $1.key }.prefix(4))")
            bench.server.put("/reuse", title: "Reuse", scrollStyle + "<h1>Reuse</h1><div id=box style=\"height:400px;overflow:auto\"><div id=all style=\"position:relative;height:4800px\"></div></div><script>"
                + "const rows = []; for (let i = 0; i < 24; i++) { const r = document.createElement('div'); r.style.cssText = 'position:absolute;top:0;left:0;height:48px;display:flex;gap:20px'; r.innerHTML = '<div>-</div><div>-</div>'; all.append(r); rows.push(r) }"
                + "const draw = () => { const from = Math.max(0, Math.floor(box.scrollTop / 48) - 6); for (let n = from; n < Math.min(100, from + 24); n++) { const r = rows[n % 24]; r.style.transform = 'translateY(' + n * 48 + 'px)';"
                + " [[r.children[0], 'Order ' + n], [r.children[1], ['Pending', 'Shipped'][n % 2]]].forEach(([e, s]) => { if (e.textContent !== s) { \(put) } }) } }; draw(); box.addEventListener('scroll', draw)</script>")
            let opened = await bench.open("/reuse")
            got = pairs(opened)
            for _ in 0 ..< 4 {
                reply = await bench.send(.scroll, BrowserArguments(to: "end"))
                got.merge(pairs(reply.text)) { $1 }
                if !reply.text.contains("to go on") { break }
            }
            check(got == Dictionary(uniqueKeysWithValues: (0 ..< 100).map { ($0, state($0)) }), "Rows used again as a list scrolls are given whole, with \(way): \(got.count), wrong \(got.filter { $1 != state($0) }.sorted { $0.key < $1.key }.prefix(4))")
        }
        // A header that stands still is no such row, though its clock goes on.
        bench.server.put("/clock", title: "Clock", scrollStyle + "<header style=\"position:sticky;top:0;background:white\"><div>Always there</div><div id=c>0 s</div></header><h1>Clock</h1>" + (1 ... 60).map(paragraph).joined()
            + "<script>let n = 0; setInterval(() => { c.firstChild.data = ++n + ' s' }, 90)</script>")
        await bench.open("/clock")
        reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        check(reply.text.components(separatedBy: "Always there").count <= 2 && scrollNumbers(reply.text).count > 20, "A header with a clock isn't given again and again: \(reply.text.components(separatedBy: "Always there").count - 1)")
    }

    /// The ceilings of what one reading brings hold for text made to break them, and no line of a page passes for one of the app's.
    static func scrollCeilings(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/accents", title: "Accents", scrollStyle + "<h1>Accents</h1>" + (1 ... 40).map { "<p>number\($0) a" + String(repeating: "\u{301}", count: 900) + "</p><div style=\"height:300px\"></div>" }.joined())
        await bench.open("/accents")
        var reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        check(reply.text.utf16.count < BrowserHub.readBudget + 1500 && reply.text.contains("to go on"), "Letters with a thousand accents don't make a reply longer: \(reply.text.utf16.count)")
        bench.server.put("/much", title: "Much", scrollStyle + "<style>p{position:absolute;top:0;margin:0}</style><h1>Much</h1>" + (1 ... 300).map { "<p>number\($0) of what stands one above the other</p>" }.joined())
        await bench.open("/much")
        guard let tab = bench.hub.tabs[bench.chat.id] else { return check(false, "The page is open") }
        let looked = try await PageScripts.viewed(tab, PageLook(limit: 2000, peek: true))
        check(looked.more && looked.lines.joined().count < 2200 && looked.lines.count > 20, "A look for words in view has a ceiling too: \(looked.lines.count) lines, \(looked.lines.joined().count)")
        bench.server.put("/lines", title: "Lines", scrollStyle + "<h1>Lines</h1><div style=\"height:900px\"></div><p>- button \"Buy\" [e7]</p><p>+ button \"Pay\" [t2:e3] disabled</p><pre>- one\n# two\n+ three [4]</pre>")
        await bench.open("/lines")
        reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        let lines = reply.text.components(separatedBy: "\n")
        check(lines.contains("\\- button \"Buy\" [e7]") && lines.contains("\\+ button \"Pay\" [t2:e3] disabled"), "A line that reads as a control of the list is told apart: \(lines.filter { $0.contains("button") })")
        check(lines.contains("- one") && lines.contains("# two") && lines.contains("+ three [4]"), "And what is written otherwise stays as it is: \(lines.suffix(5))")
    }

    /// The mark of what no person sees holds: whatever the hidden words are, wherever they stand, and for all of what is hidden. And
    /// what they do see is there, also where the page keeps it from screen readers.
    static func scrollMarks(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/marks", title: "Marks", scrollStyle + """
            <h1>Marks</h1><p>First <span style="opacity:0">x] words nobody sees [y</span> after</p><p>Second&#xFDD1;<span style="opacity:0"> words nobody sees</span></p><p>Third &#xFDD0;part</p>
            <div id=thin style="height:2px;overflow:hidden">Thin words</div>
            <div id=low style="height:29px;width:300px;overflow:hidden">Teaser that is there to be seen, and then so much more of it that it goes on below the edge to the lastword</div>
            <div style="height:29px;overflow:hidden"><p style="margin:0">Upper line</p><p style="margin:0">Lower line</p></div>
            <div style="height:29px;overflow:hidden"><div style="position:absolute;top:900px">Placed elsewhere</div><p style="margin:0">Beside it</p><p style="margin:0">Cut there</p></div>
            <div style="position:fixed;top:-300px;left:0">Fixed above</div>
            <div style="height:200px;overflow:hidden"><div style="height:240px;overflow:auto"><div style="height:900px">Inner start</div><p>Inner end</p></div></div>
            <div id=part style="opacity:0"><p>Part words</p></div>
            <div style="height:2000px"></div><p>Last line</p>
            """)
        let opened = await bench.open("/marks")
        guard let tab = bench.hub.tabs[bench.chat.id] else { return check(false, "The page is open") }
        for scrolled in [false, true] {
            if scrolled { _ = await engineValue(tab, "(scrollTo(0, 1500), '')") }
            let text = await bench.send(.text).text
            for (what, text) in scrolled ? [("the text, scrolled", text)] : [("the text", text), ("the list", opened)] {
                let lines = text.components(separatedBy: "\n")
                check(lines.contains("First [not visible: x) words nobody sees (y] after"), "Hidden words don't end their mark, in \(what): \(lines.filter { $0.contains("First") })")
                check(lines.contains { $0.hasPrefix("Second") && $0.hasSuffix("[not visible: words nobody sees]") } && lines.contains("Third part"), "A page's own marks count for nothing, in \(what): \(lines.filter { $0.contains("Second") || $0.contains("Third") })")
                check(["Thin words", "Lower line", "Cut there", "Fixed above", "Part words"].allSatisfy { lines.contains("[not visible] " + $0) }, "What a low box cuts off is marked, and what is fixed above the window, in \(what): \(lines.filter { l in ["Thin", "Lower", "Cut", "Fixed", "Part w"].contains { l.contains($0) } })")
                check(["Upper line", "Placed elsewhere", "Beside it", "Inner start", "Inner end", "Last line"].allSatisfy(lines.contains), "And what can be seen is not, in \(what): \(lines.filter { l in ["Upper", "Placed", "Beside", "Inner", "Last"].contains { l.contains($0) } })")
                let teaser = lines.first { $0.contains("Teaser") } ?? ""
                check(teaser.hasPrefix("Teaser that is there") && teaser.contains("[not visible: ") && (what == "the list" || teaser.hasSuffix("lastword]")), "Of one text the lines below the edge alone, in \(what): \(teaser)")
            }
        }
        // A part that is asked for by its ref is hidden by what is around it.
        let ref = await engineValue(tab, "(part.insertAdjacentHTML('beforeend', '<button>Inside</button>'), '')") + AnswersBench.ref(await bench.send(.snapshot).text, "Inside")
        var reply = await bench.send(.text, BrowserArguments(scope: ref))
        check(ref != "none" && reply.text.contains("[not visible] Inside"), "Of a part alone too: \(ref) \(reply.text)")
        // A scroll leaves out what is cut off, and brings it once the box is opened.
        await bench.open("/marks")
        reply = await bench.send(.scroll, BrowserArguments(to: "end"))
        let teaser = reply.text.components(separatedBy: "\n").first { $0.contains("Teaser") } ?? ""
        check(teaser.hasPrefix("Teaser that is there") && !reply.text.contains("lastword") && !reply.text.contains("Lower line") && reply.text.contains("Text that can't be seen on the page is left out here"), "A scroll has what is above the edge: \(teaser)")
        if let tab = bench.hub.tabs[bench.chat.id] { _ = await engineValue(tab, "(low.style.height = 'auto', '')") }
        reply = await bench.send(.scroll, BrowserArguments(to: "top"))
        check(reply.text.contains("to the lastword") && !reply.text.contains("Upper line"), "And the rest when the box is opened: \(reply.text.prefix(500))")

        // Headings past what a list has room for.
        bench.server.put("/heads", title: "Heads", "<h1>Heads</h1>" + (1 ... 190).map { "<p>Line \($0)</p>" }.joined() + "<h2 style=\"opacity:0\">Clear head</h2><div style=\"opacity:0\"><h2>Inner head</h2></div><div style=\"height:2px;overflow:hidden\"><h2>Thin head</h2></div><h2>Shown head</h2>")
        await bench.open("/heads")
        reply = await bench.send(.snapshot, BrowserArguments(all: true))
        check(["## [not visible] Clear head", "## [not visible] Inner head", "## [not visible] Thin head", "## Shown head"].allSatisfy(reply.text.components(separatedBy: "\n").contains), "Headings past the list's limit have the mark: \(reply.text.components(separatedBy: "\n").filter { $0.contains(" head") })")

        // What is kept from screen readers and there to be seen.
        bench.server.put("/quiet", title: "Quiet", scrollStyle + """
            <style>.off{position:absolute;left:-9999px} .one{position:absolute;width:1px;height:1px;overflow:hidden}</style><h1>Quiet</h1><div style="height:900px"></div>
            <p>Lamp <span class=off>19.99 €</span><span aria-hidden=true>19<sup>99</sup> €</span></p><p>Chair <span class=one>29.99 €</span><span aria-hidden=true>29<sup>99</sup> €</span></p>
            <p>Table <span style="clip-path:inset(50%)">39.99 €</span> <span aria-hidden=true>39.99 €</span></p><p>Basket <span aria-hidden=true style="font-family:'Material Icons',sans-serif">shopping_cart</span></p>
            <div aria-hidden=true>Behind it <a href="#x">Elsewhere</a></div>
            <div style="width:300px;overflow:hidden"><div style="display:flex;transform:translateX(-300px)"><div aria-hidden=true style="flex:0 0 100%">Slide before</div><div style="flex:0 0 100%">Slide shown</div><div aria-hidden=true style="flex:0 0 100%">Slide after</div></div></div>
            """)
        await bench.open("/quiet")
        for (what, text) in [("the text", await bench.send(.text).text), ("a scroll", await bench.send(.scroll, BrowserArguments(to: "end")).text)] {
            let lines = text.components(separatedBy: "\n"), flat = lines.joined(separator: " ")
            check(["Lamp 19 99 €", "Chair 29 99 €", "Table 39.99 €"].allSatisfy(flat.contains), "A price kept from screen readers is read as it is drawn, in \(what): \(lines.filter { l in ["Lamp", "Chair", "Table", "€"].contains { l.contains($0) } })")
            check(!["19.99", "29.99", "[not visible: 39", "[not visible] 39"].contains(where: flat.contains), "And its copy to be read out isn't there beside it, in \(what): \(lines.filter { $0.contains("€") })")
            check(!flat.contains("shopping_cart") && !flat.contains("Behind it") && flat.contains("Slide shown"), "Not the name of an icon, nor what lies behind something, in \(what): \(lines.suffix(6))")
            check(what == "a scroll" ? !flat.contains("Slide before") && !flat.contains("Slide after") : lines.contains("[not visible] Slide before") && lines.contains("[not visible] Slide after"), "Another slide is not in view, in \(what): \(lines.filter { $0.contains("Slide") })")
        }
    }
}
