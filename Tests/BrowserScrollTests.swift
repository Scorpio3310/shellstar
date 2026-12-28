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
}
