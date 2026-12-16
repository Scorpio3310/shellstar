import AppKit
import Foundation

// The parts together, as a chat in the window uses them: the helper a harness runs, the control socket, the hub,
// the engine and the page library, on pages of a loopback server. Each part has its own checks with stand-ins
// for the others; these find what only shows when the real ones meet.
extension Tests {
    static func browserTogether(_ temp: URL) async throws {
        let helper = fm.currentDirectoryPath + "/build/shellstar-browser"
        guard fm.isExecutableFile(atPath: helper) else { fatalError("FAILED: build/shellstar-browser is there. Tests/browser.sh builds it") }
        var template = Array("/private/tmp/ost.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { fatalError("FAILED: a short folder for the socket") }
        let short = URL(fileURLWithPath: String(cString: made))
        scratch.append(short)
        defer { try? fm.removeItem(at: short) }
        let socket = short.appendingPathComponent("browser.sock")

        let server = try EngineServer()
        defer { server.stop() }
        server.put("/", title: "Shop", #"<h1>Shop</h1><nav><a href="/login">Sign In</a></nav>"#)
        server.put("/login", title: "Sign In", #"""
            <h1>Sign In</h1>
            <form id="form"><label for="email">Email</label> <input id="email" type="email">
            <label for="password">Password</label> <input id="password" type="password">
            <button type="submit">Sign In</button></form><p id="out"></p>
            <script>
            document.getElementById('form').addEventListener('submit', event => {
                event.preventDefault()
                const email = document.getElementById('email').value, password = document.getElementById('password').value
                const out = document.getElementById('out')
                if (!password) { out.textContent = 'Enter your password.'; console.error('sign-in refused'); return }
                setTimeout(() => { out.textContent = 'Signed in as ' + email + '.'; console.log('signed in') }, 500)
            })
            </script>
            """#)

        let hub = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: temp.path, model: "demo-model", tool: "codex", phase: .running, title: "Together")
        // This process stands for the chat's shell: the helpers it starts are the chat's.
        let control = BrowserControl(socket: socket, leaders: { [(id: chat.id, leader: getpid())] }) { request, _ in
            await hub.perform(request, for: chat)
        }
        try control.start()
        defer {
            control.stop()
            hub.close(chat.id)
        }

        struct Run: Sendable { let code: Int32; let out: String; let err: String }
        // Runs the helper off the main actor, which the hub needs meanwhile.
        func run(_ words: [String], input: String? = nil) async -> Run {
            let socketPath = socket.path, home = temp.path
            return await withCheckedContinuation { (done: CheckedContinuation<Run, Never>) in
                DispatchQueue.global().async {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: helper)
                    process.arguments = words + ["--socket", socketPath]
                    process.environment = ["HOME": home, "PATH": "/usr/bin:/bin"]
                    let out = Pipe(), err = Pipe(), feed = Pipe()
                    (process.standardOutput, process.standardError, process.standardInput) = (out, err, feed)
                    do { try process.run() } catch { done.resume(returning: Run(code: -1, out: "", err: "\(error)")); return }
                    if let input { feed.fileHandleForWriting.write(Data(input.utf8)) }
                    try? feed.fileHandleForWriting.close()
                    let text = out.fileHandleForReading.readDataToEndOfFile(), problem = err.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    done.resume(returning: Run(code: process.terminationStatus, out: String(decoding: text, as: UTF8.self),
                                               err: String(decoding: problem, as: UTF8.self)))
                }
            }
        }
        func ref(_ text: String, _ role: String, _ name: String) -> String? {
            let pattern = "- \(role) \"\(NSRegularExpression.escapedPattern(for: name))\"[^\\n]*?\\[(e\\d+)\\]"
            guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }

        // The command line, as Pi's agent uses it.
        let opened = await run(["open", server.url("/").absoluteString])
        check(opened.code == 0 && opened.out.contains("Shop"), "The helper opens a page through the app, and the reply names it")
        check(hub.tabs[chat.id] != nil, "The chat that asked has a tab now")
        let first = await run(["snapshot"])
        check(first.code == 0 && first.out.contains("<untrusted-content"), "A snapshot comes back between the untrusted-content markers")
        guard let link = ref(first.out, "link", "Sign In") else { fatalError("FAILED: a snapshot lists the page's link with a ref:\n\(first.out)") }
        let clicked = await run(["click", link])
        check(clicked.code == 0 && clicked.out.contains("Page: ") && clicked.out.contains("/login") && !clicked.out.contains("take a new snapshot")
              && server.asked("/login"), "A click by ref follows the link, and the reply lists the page it came to")
        let form = await run(["snapshot"])
        guard let email = ref(form.out, "textbox", "Email"), let password = ref(form.out, "textbox", "Password"),
              let button = ref(form.out, "button", "Sign In") else { fatalError("FAILED: the form's fields have refs:\n\(form.out)") }

        let filled = await run(["fill", email, "ada@example.test"])
        check(filled.code == 0 && filled.out.contains("ada@example.test"), "fill types into the field and says what it holds now")
        _ = await run(["click", button])
        let refused = await run(["wait", "Enter your password."])
        check(refused.code == 0, "wait sees the form's error")
        let console = await run(["console"])
        check(console.code == 0 && console.out.contains("sign-in refused"), "console has the page's error line")

        _ = await run(["fill", password, "lovelace-1815"])
        let masked = await run(["snapshot"])
        check(masked.out.contains("••••") && !masked.out.contains("lovelace-1815"), "A snapshot never shows what a password field holds")
        _ = await run(["click", button])
        let late = await run(["wait", "Signed in as", "--timeout", "10"])
        check(late.code == 0, "wait waits for text that comes half a second later")
        let text = await run(["text"])
        check(text.out.contains("Signed in as ada@example.test."), "text reads the page")
        check(hub.steps[chat.id]?.contains { $0.summary.contains("Clicked") } == true, "The hub keeps the steps for the pane")

        // The person takes the browser over: the agent may read, not act.
        hub.takeOver(chat.id)
        let held = await run(["click", button])
        check(held.code == 1 && held.err.lowercased().contains("person"), "While the person has the browser, a click is refused and says why")
        let read = await run(["text"])
        check(read.code == 0, "Reading still works then")
        hub.handBack(chat.id)

        // A site on the internet asks the person first. Unanswered, it counts as Don't Allow, and nothing is fetched.
        hub.patience = .milliseconds(300)
        let away = await run(["open", "https://example.com/"])
        check(away.code == 1 && away.err.contains("example.com") && hub.approvals[chat.id] == nil,
              "A site that was not allowed is refused when the person does not answer, and the question goes")

        // MCP, as Claude Code, Codex and OpenCode use it.
        let messages = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"codex-mcp-client","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"browser_text","arguments":{}}}"#,
        ].joined(separator: "\n") + "\n"
        let mcp = await run(["--mcp"], input: messages)
        let lines = mcp.out.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let listed = ((lines.first { $0["id"] as? Int == 2 }?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.count
        let called = lines.first { $0["id"] as? Int == 3 }?["result"] as? [String: Any]
        let words = ((called?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        check(mcp.code == 0 && listed == BrowserTool.all.count && called?["isError"] as? Bool != true && words.contains("Signed in as"),
              "Over MCP the helper lists every tool, and a call reaches the same tab")
    }
}
