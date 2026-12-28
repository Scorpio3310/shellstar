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
}
