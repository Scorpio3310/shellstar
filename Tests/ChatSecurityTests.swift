import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What a chat must not get past the person with (SHELLSTAR_TEST_ONLY=security): the approval card, the links and files of
/// the conversation, the question about a folder, and the proxies of other chats. Nothing here opens, starts or sends
/// anything outside this Mac.
extension Tests {
    @MainActor static func security(_ temp: URL) async throws {
        try securityFolders(temp)
        try await securityStarts()
        securityMarks()
        securitySecrets()
        securityRules()
        securityFiles(temp)
        try await securityCard(temp)
        try await securityProxies(temp)
    }

    private static func until(_ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + .seconds(5)
        while !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    // MARK: Folders

    /// OpenCode outside a repository uses what any folder above brings; a yes covers a folder by where it really is, and
    /// never the whole home folder.
    @MainActor private static func securityFolders(_ temp: URL) throws {
        let base = temp.appendingPathComponent("security-folders").resolvingSymlinksInPath()
        func folder(_ path: String) throws -> URL {
            let url = base.appendingPathComponent(path)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        let app = try folder("someone/archive/app"), person = base.appendingPathComponent("someone")
        _ = try folder("someone/archive/.opencode/plugin")
        try #"{"plugin":["./x.js"]}"#.write(to: base.appendingPathComponent("someone/archive/opencode.json"), atomically: true, encoding: .utf8)
        try "{}".write(to: person.appendingPathComponent("opencode.json"), atomically: true, encoding: .utf8)
        let none = base.appendingPathComponent("nobody")
        let homes = ChatFolderTrust.Homes(claude: none.appendingPathComponent("c"), codex: none, copilot: none, qwen: none, person: person.path)
        guard let defaults = LooseDefaults(suiteName: nil) else { return check(false, "A record of the check's own") }
        let record = ChatFolderTrust.Record(defaults: defaults)
        func needed(_ folder: URL, _ harness: String = "opencode") -> ChatFolderTrust? {
            ChatFolderTrust.needed(harness: harness, folder: folder.path, homes: homes, record: record)
        }
        let asked = needed(app), above = base.appendingPathComponent("someone/archive").path
        check(OpenCodeRules.files(folder: app.path, environment: ["HOME": none.path]).count == 2
              && asked?.folder == app.path && asked?.found == [above + "/opencode.json", above + "/.opencode/plugin"].map(shortened)
              && asked?.detail.hasPrefix("Above it, and used here too: ") == true,
              "OpenCode in a folder of an unpacked archive is asked about for what the archive brings, but not for the person's own files: \(asked?.found ?? [])")
        check(needed(try folder("someone/plain")) == nil && needed(app, "omp") == nil,
              "A folder with nothing above it but the person's own is not asked about, nor another harness for what it does not use")
        // A folder trusted by a link, which then leads elsewhere.
        let good = try folder("work/good"), bad = try folder("work/bad"), link = base.appendingPathComponent("work/link")
        for place in [good, bad] { try "{}".write(to: place.appendingPathComponent("opencode.json"), atomically: true, encoding: .utf8) }
        try fm.createSymbolicLink(at: link, withDestinationURL: good)
        if let trust = needed(link) { record.keep(trust) }
        let before = needed(link) == nil && needed(good) == nil
        try fm.removeItem(at: link)
        try fm.createSymbolicLink(at: link, withDestinationURL: bad)
        check(before && needed(link) != nil, "A link the person trusted is asked about again once it leads to another folder")
        // A home folder kept in git.
        _ = try folder("someone/.git")
        let inner = needed(app)
        check(inner?.folder == app.path && inner?.found.contains(shortened(above + "/opencode.json")) == true,
              "Where the home folder is a repository, the question is about the chat's folder and not about all of it: \(inner?.folder ?? "none")")
    }

    /// A folder that brought nothing to run when the chat began is asked about when it brings something by the next start.
    @MainActor private static func securityStarts() async throws {
        final class Log { var made = 0, asks = 0, brings = false, kept = false }
        let log = Log()
        let conversation = ChatSessionController(harness: "opencode", folder: "/someone/repo", model: "m") { _ in
            log.made += 1
            return FakeChatEngine(harness: "opencode")
        }
        conversation.gate = ChatFolderGate(ask: { harness, folder in
            log.asks += 1
            return log.brings && !log.kept ? ChatFolderTrust(harness: harness, folder: folder, found: [".opencode/plugin"]) : nil
        }, keep: { _ in log.kept = true })
        conversation.begin()
        _ = await until { conversation.running }
        log.brings = true
        await conversation.restart()
        _ = await until { conversation.running || conversation.folderTrust != nil }
        check(conversation.folderTrust != nil && log.made == 1, "A chat that starts again is asked about a plugin that came into its folder meanwhile")
        conversation.trustFolder()
        _ = await until { conversation.running }
        await conversation.restart()
        _ = await until { conversation.running }
        check(conversation.folderTrust == nil && log.made == 3, "Once trusted it is not asked about again")
        await conversation.end()
    }

    // MARK: Words

    private static func securityMarks() {
        check(ChatMarks.shown("git status \u{202E}hsup tig\u{202C}") == "git status ‹U+202E›hsup tig‹U+202C›"
              && ChatMarks.shown("a\u{1B}[2Kb\r\u{7}") == "a‹U+001B›[2Kb‹U+000D›‹U+0007›" && ChatMarks.shown("rm\u{A0}-rf\u{200B} ~") == "rm‹U+00A0›-rf‹U+200B› ~"
              && ChatMarks.shown("x\u{E0041}\u{3164}\u{2028}y") == "x‹U+E0041›‹U+3164›‹U+2028›y"
              && ChatMarks.shown("👍\u{E0068}\u{E0069}") == "👍‹U+E0068›‹U+E0069›"
              && ChatMarks.shown("🏴" + String(repeating: "\u{E0061}", count: 9)).hasSuffix("‹U+E0061›‹U+E0061›"),
              "Characters that turn the text, that a terminal acts on, and that do not show are marked")
        let plain = "printf 'Žiga — 日本語 👩‍💻 🏴󠁧󠁢󠁥󠁮󠁧󠁿 ❤️'\n\techo done"
        check(ChatMarks.shown(plain) == plain && !ChatMarks.hidden(plain) && ChatMarks.note(plain) == nil
              && ChatMarks.note("a‹U+00A0›b‹U+200B›") == "Marks such as ‹U+00A0› stand for characters that don’t show.", "Letters, line breaks, tabs and emoji made of more than one stay")
        let json = "{\n  \"command\" : \"ls \u{202E}x\u{E0001}\"\n}", escaped = ChatMarks.escaped(json)
        check(escaped.contains(#"ls \u202ex\udb40\udc01"#)
              && ((try? JSONSerialization.jsonObject(with: Data(escaped.utf8))) as? [String: String])?["command"] == "ls \u{202E}x\u{E0001}",
              "An input shown as JSON has their escapes, and says the same")
        let folder = "/Users/me/app"
        check(ChatToolWords.short("cat /Users/me/app/src/a.ts '/Users/me/app/b'", folder: folder) == "cat src/a.ts 'b'"
              && ChatToolWords.short("rm -rf /backup/Users/me/app/x", folder: folder) == "rm -rf /backup/Users/me/app/x"
              && ChatToolWords.short("rm -rf /Users/me/app/", folder: folder) == "rm -rf ./" && ChatToolWords.short("/Users/me/app/", folder: folder) == "./"
              && ChatToolWords.short("a", folder: "/") == "a",
              "The project's folder is left off where a path begins with it, and only there")
    }

    private static func securitySecrets() {
        let held = ["GITHUB_TOKEN=ghx4k2 npm publish", "export AWS_SECRET_ACCESS_KEY='abcd1234'", "curl -H 'Authorization: Bearer abc.def.ghi' https://x.test",
                    "curl -H \"X-Api-Key: 12345678\" https://x.test", "curl -u me:hunter22 https://x.test", "git clone https://me:hunter22@x.test/a.git",
                    "curl 'https://x.test/?access_token=abcdef12&x=1'", "mysql --password=hunter22 db", "tool --api-key abcdef1234",
                    "echo sk-ant-REDACTED", "echo ghp_abcdefghijklmnopqrstuvwxyz0123456789", "curl -d '{\"password\": \"hunter22\"}' https://x.test",
                    "echo AKIAIOSFODNN7EXAMPLE", "Cookie: session=abcdef0123", "MYSQL_PWD=hunter22 mysql db",
                    "helm install x --set auth.password=hunter22", "npm config set //registry.example.com/:_authToken=abcd1234"]
        let free = ["npm test -- cart", "GITHUB_TOKEN=$GITHUB_TOKEN npm publish", "curl -H \"Authorization: Bearer $TOKEN\" https://x.test", "git push origin main",
                    "grep -rn password src", "npm run test:auth", "curl http://localhost:3000/login", "ls ~/secrets", "docker run -u 1000:1000 alpine",
                    "echo \"token: ${TOKEN}\"", "git log --author=me --format=%h", "rg 'api_key' --type ts", "ssh me@host.test ls",
                    "curl -d '{\"max_tokens\": 4096}' http://127.0.0.1:8000/v1/chat/completions", "TOKENIZERS_PARALLELISM=false python3 run.py",
                    "PWD=/someone/cart make", "export API_KEY=\"$(cat key.txt)\"", "API_KEY=<your key> npm start"]
        let missed = held.filter { !ChatSecrets.held(in: $0) }, wrong = free.filter(ChatSecrets.held)
        check(missed.isEmpty && wrong.isEmpty, "A key, a token or a password written in a command is seen, and a variable's name is not one"
              + (missed.isEmpty ? "" : "; missed: \(missed)") + (wrong.isEmpty ? "" : "; wrong: \(wrong)"))
        // The model writes the command: no text of its choice may keep the app busy.
        let hostile = ["QUJDREVGR0hJSktM", "x-", "-a", "token", "eyJ", "://a", "://a:b", "-u a", " --token", "a.", "\"token\" : ", "cookie:"]
        let clock = ContinuousClock(), slow = hostile.filter { part in
            let text = String(repeating: part, count: 100_000 / part.count)
            return clock.measure { _ = (ChatSecrets.held(in: text), ChatMarks.shown(text)) } > .seconds(1)
        }
        check(slow.isEmpty, "A command of 100 KB is looked through at once, however it is made\(slow.isEmpty ? "" : ": \(slow)")")
        let all: [ChatApproval.Option] = [.once, .session, .always, .deny]
        func titles(_ harness: String, _ command: String, _ options: [ChatApproval.Option] = all) -> [String] {
            let answers = ChatApprovalWords.answers(ChatApproval(tool: nil, kind: .execute, summary: command, options: options), harness: harness, command: command)
            return ([answers.deny].compactMap { $0 } + answers.buttons + answers.more).map(\.title)
        }
        let secret = held[0]
        check(titles("claude", secret) == ["Deny", "Allow Once"] && titles("codex", secret) == ["Deny", "Allow This Command for This Chat", "Allow Once"]
              && titles("qwen", secret) == ["Deny", "Allow Once"] && titles("claude", "npm test").count == 4,
              "A command with one can be allowed once only: no answer that would write it into a file is offered")
        check(titles("goose", secret, [.always, .deny]).count == 2, "Unless there is no other way to allow it")
    }

    private static func securityRules() {
        var claude = ChatApproval(tool: nil, kind: .execute, summary: "npm run test", options: [.once, .session, .always, .deny])
        claude.rules = ["Bash(npm run:*)", "Bash(git \u{202E}add:*)"]
        let answers = ChatApprovalWords.answers(claude, harness: "claude", command: "npm run test")
        let rule = "Bash(npm run:*), Bash(git ‹U+202E›add:*)"
        check(answers.buttons.first?.help == "Saves a rule in .claude/settings.local.json: " + rule && answers.more.first?.keeps == "Until this chat ends: " + rule
              && answers.once?.help == "Only this time" && ChatApprovalWords.ruled(claude, answers: answers, harness: "claude") == "Commands like this: " + rule,
              "The card, the help and the menu say the rule itself that is saved")
        var codex = claude
        codex.rules = ["npm run test"]
        let own = ChatApprovalWords.answers(codex, harness: "codex", command: "npm run test")
        check(own.more.first?.keeps == "Saves a rule in ~/.codex/rules/default.rules, which every project follows: commands that start with “npm run test”"
              && own.buttons.first?.help == "Until this chat ends."
              && ChatApprovalWords.ruled(codex, answers: own, harness: "codex") == "Commands like this start with “npm run test”",
              "Codex's rule is its answer for good alone")
        var tool = codex
        tool.kind = .other
        check(ChatApprovalWords.rule(.always, tool, harness: "codex") == nil, "and a tool of an MCP server has none")
        claude.rules = []
        let bare = ChatApprovalWords.answers(claude, harness: "claude")
        check(bare.buttons.first?.help == "Saves a rule in .claude/settings.local.json." && ChatApprovalWords.ruled(claude, answers: bare, harness: "claude") == nil,
              "Without the harness's words the card says what it said")
        func call(_ input: String) -> ChatToolCall {
            ChatToolCall(name: "Bash", kind: .execute, title: "ls", input: input, inputState: .whole)
        }
        check(ChatToolWords.circumstances(call(#"{"command":"ls","dangerouslyDisableSandbox":true,"run_in_background":true}"#), harness: "claude", folder: "/p")
                == "Runs outside Claude Code’s sandbox. Keeps running in the background."
              && ChatToolWords.circumstances(call(#"{"command":"ls","cwd":"/elsewhere"}"#), harness: "codex", folder: "/p") == "Runs in /elsewhere."
              && ChatToolWords.circumstances(call(#"{"command":"ls","cwd":"/p/"}"#), harness: "codex", folder: "/p") == nil,
              "What is not in the command is said: outside the sandbox, in the background, in another folder")
    }

    // MARK: Files and links

    @MainActor private static func securityFiles(_ temp: URL) {
        let folder = temp.appendingPathComponent("security-files")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        func opening(_ name: String) -> ChatFiles.Opening {
            let file = folder.appendingPathComponent(name)
            if !fm.fileExists(atPath: file.path) { try? Data("#!/bin/sh\n".utf8).write(to: file) }
            return ChatFiles.opening(file)
        }
        let scripts = ["setup.command", "build.tool", "run.sh", "x.py", "x.js", "x.applescript", "Makefile", "main.go", "x.plist"].filter { opening($0) != .text }
        check(scripts.isEmpty, "Scripts and code open as text, never in the app that runs them: \(scripts)")
        let installers = ["x.terminal", "x.webloc", "x.inetloc", "x.url", "x.mobileconfig", "x.pkg", "x.jar", "x.scpt", "x.dmg", "x.zip", "x.shortcut", "x.p12"]
            .filter { opening($0) != .finder }
        check(installers.isEmpty, "What installs, unpacks or leads elsewhere is shown in Finder: \(installers)")
        let documents = ["notes.md", "x.html", "x.csv", "x.pdf", "x.png", "x.mp4", "x.txt", "x.json"].filter {
            if case .app = opening($0) { false } else { true }
        }
        check(documents.isEmpty, "Documents open in their own apps: \(documents)")
        final class Log { var asked: [String] = [], left: [String] = [], shown: [String] = [], yes = false }
        let log = Log()
        let links = ChatLinks(folder: folder.path, local: { _ in true }, ask: { log.asked.append($0.absoluteString); return log.yes },
                              leave: { log.left.append($0.absoluteString) },
                              show: { file, _, _ in log.shown.append(file.path) })
        func click(_ address: String) -> Bool { links.open(URL(string: address)!) }
        let taken = ["https://example.com/a", "http://localhost:3000/", "mailto:a@example.com", "x-probe:run?x=1", "smb://example.com/a", "file:///no/such/file",
                     "no/such/file.ts", "shellstar-file:/no/such/file"].map(click)
        check(taken.allSatisfy { $0 } && log.left == ["https://example.com/a", "mailto:a@example.com"] && log.asked == ["x-probe:run?x=1", "smb://example.com/a"]
              && log.shown == ["/no/such/file"],
              "Pages and mail addresses open, any other address is asked about whole, and none is left to the text view")
        log.yes = true
        _ = click("x-probe:run?x=1")
        check(log.left.last == "x-probe:run?x=1" && ChatLinks.question(app: "Terminal.app") == "Open this address in Terminal?", "A yes opens it")
    }

    // MARK: The card

    /// The approval card of a command, in a conversation that waits for its answer once `ready` says so.
    @MainActor static func securityCard(_ command: String, detail: String? = nil, rules: [String] = [], purpose: String? = nil, more: [String: Any] = [:],
                                        harness: String = "claude", state: PickerState) throws -> (card: AnyView, engine: FakeChatEngine, ready: () -> Bool) {
        var input = more
        input["command"] = command
        input["description"] = purpose
        let written = String(decoding: try JSONSerialization.data(withJSONObject: input), as: UTF8.self)
        var approval = ChatApproval(tool: "c", kind: .execute, summary: command, detail: detail, options: [.once, .session, .always, .deny])
        approval.rules = rules
        let engine = FakeChatEngine(harness: harness), asked = approval
        let conversation = ChatSessionController(harness: harness, folder: "/someone/cart", model: "m") { _ in engine }
        Task {
            try await conversation.send("Go")
            await engine.say(.toolStarted(id: "c", name: "Bash", kind: .execute, title: command), .toolInput(id: "c", written), .approval(id: "a", asked))
        }
        return (AnyView(ChatApprovalCard(state: state, conversation: conversation, id: "a", approval: approval)), engine,
                { conversation.transcript.pendingApproval != nil })
    }

    @MainActor private static func securityCard(_ temp: URL) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(temp.appendingPathComponent("security-card")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        func lines(_ count: Int) -> String { (1 ... count).map { "echo step \($0)" }.joined(separator: "\n") }
        /// The card in a window that is not shown, and the scroll views in it.
        func shown(_ command: String) async throws -> (window: NSWindow, height: CGFloat, scroll: NSScrollView?, engine: FakeChatEngine) {
            let (card, engine, ready) = try securityCard(command, state: state)
            _ = await until(ready)
            let host = NSHostingView(rootView: card.frame(width: 640).fixedSize(horizontal: false, vertical: true))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            func find(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first }
            return (window, host.fittingSize.height, find(host), engine)
        }
        let short = try await shown(lines(1)), ten = try await shown(lines(9)), long = try await shown(lines(60))
        let document = long.scroll?.documentView?.frame.height ?? 0
        print("       card heights: 1 line \(Int(short.height)), 9 lines \(Int(ten.height)), 60 lines \(Int(long.height)); its text is \(Int(document)) tall")
        check(short.scroll == nil && ten.scroll == nil && ten.height > short.height + 100 && long.scroll != nil && long.height < ten.height + 60 && document > 700,
              "A command shows whole in the card, and one longer than its box scrolls in it to its end")
        let answers = ChatApprovalWords.answers(ChatApproval(tool: nil, kind: .execute, summary: "x", options: [.once, .session, .always, .deny]), harness: "claude")
        func key(_ answer: ChatApprovalWords.Answer?, seen: Bool) -> ChatCardKey? {
            answer.map { ChatApprovalWords.key($0, of: answers, first: true, note: "", finding: false, seen: seen) }
        }
        check(key(answers.once, seen: false) == ChatCardKey.none && key(answers.remembered, seen: false) == ChatCardKey.none && key(answers.deny, seen: false) == .escape
              && key(answers.once, seen: true) == .command && key(answers.remembered, seen: true) == .optionCommand,
              "No key allows a command whose end has not been in view; Esc still denies")
        // An animated scroll doesn't move while the Mac's display is off.
        ChatMotion.still = true
        defer { ChatMotion.still = false }
        // The keys themselves: how many times ⌘↩ is pressed until the command is allowed.
        func presses(_ card: (window: NSWindow, height: CGFloat, scroll: NSScrollView?, engine: FakeChatEngine)) async throws -> (count: Int, end: CGFloat) {
            for count in 1 ... 12 {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: card.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                             isARepeat: false, keyCode: 36)!
                let end = card.scroll.map { $0.contentView.bounds.maxY } ?? 0
                _ = card.window.contentView?.performKeyEquivalent(with: event)
                try await Task.sleep(for: .milliseconds(400))
                if await card.engine.asked.contains("respond a once") { return (count, end) }
            }
            return (0, 0)
        }
        let once = try await presses(short), whole = try await presses(ten), read = try await presses(long)
        print("       ⌘↩ allows after \(once.count), \(whole.count) and \(read.count) presses; the long one was at \(Int(read.end)) of \(Int(document))")
        check(once.count == 1 && whole.count == 1 && read.count > 3 && read.end >= document - 3,
              "⌘↩ allows a command that is whole in view at once, and a longer one only after it has gone through it to the end")
        for shown in [short, ten, long] { shown.window.close() }
        let clock = ContinuousClock(), large = "cat > a.txt <<'END'\n" + String(repeating: "a line of the file, as long as many are in a source file\n", count: 1_800) + "END"
        let spent = try await clock.measure { let made = try await shown(large); made.window.close() }
        print("       a command of \(large.utf8.count / 1024) KB is laid out in \(spent)")
        check(spent < .seconds(6), "A command that writes a file of 100 KB is shown too")
    }

    /// SHELLSTAR_RENDER_ONLY=approval: the card of commands of every kind it has to show whole.
    @MainActor static func renderApproval(_ state: PickerState, _ suffix: String, _ render: (AnyView, String, NSSize) throws -> Void) throws {
        let script = (1 ... 40).map { "echo step \($0) >> build/log.txt" }.joined(separator: "\n") + "\nrm -rf build"
        let cards: [(String, String, String?, [String], String?, [String: Any], String)] = [
            ("Short", "npm test -- cart", nil, [], "Run the cart tests", [:], "claude"),
            ("Rule", "npm test -- cart", "This command requires approval", ["Bash(npm test:*)"], "Run the cart tests", [:], "claude"),
            ("Rule-Codex", "npm test -- cart", nil, ["npm test"], nil, ["cwd": "/someone/other"], "codex"),
            ("Four", "cd build\nmake clean\nmake all\nmake install", nil, [], nil, [:], "claude"),
            ("Lines", script, nil, ["Bash(echo:*)"], "Write the log", [:], "claude"),
            ("Long", "curl -sS https://example.com/api/v2/orders" + (1 ... 60).map { " --data-urlencode 'item\($0)=value \($0)'" }.joined(), nil, [], nil, [:], "claude"),
            ("Hidden", "git status \u{202E}hsup tig\u{202C} && cat\u{A0}notes.md\u{200B}", nil, [], "Show the state", [:], "claude"),
            ("Secret", "GITHUB_TOKEN=ghx4k2abcd npm publish", nil, ["Bash(GITHUB_TOKEN=ghx4k2abcd npm publish)"], "Publish", [:], "claude"),
            ("Outside", "docker compose up", nil, [], nil, ["dangerouslyDisableSandbox": true, "run_in_background": true], "claude"),
        ]
        for (name, command, detail, rules, purpose, more, harness) in cards {
            let (card, _, ready) = try securityCard(command, detail: detail, rules: rules, purpose: purpose, more: more, harness: harness, state: state)
            let end = Date().addingTimeInterval(5)
            while !ready(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            let page = AnyView(card.frame(width: 680).fixedSize(horizontal: false, vertical: true).padding(16).background(ChatColumn.page))
            try render(page, "Approval-\(name)-" + suffix, NSHostingView(rootView: page).fittingSize)
        }
    }

    // MARK: Other chats' proxies

    /// A blocked chat runs under Block Internet's sandbox and beside a chat that is not blocked. Nothing in it reaches the
    /// network by that chat's proxy, also not by saying that it is one of its programs.
    @MainActor private static func securityProxies(_ temp: URL) async throws {
        // A program that is not one of macOS's own, as Node's and Homebrew's are: macOS shows the variables of those.
        let source = temp.appendingPathComponent("get.c"), get = temp.appendingPathComponent("get")
        try #"""
            #include <arpa/inet.h>
            #include <stdio.h>
            #include <stdlib.h>
            #include <string.h>
            #include <unistd.h>
            int main(int n, char **a) {
              if (n > 4) { if (fork()) return 0; setsid(); if (fork()) return 0; usleep(300000); freopen(a[4], "w", stdout); }
              int s = socket(AF_INET, SOCK_STREAM, 0);
              struct sockaddr_in to = {.sin_family = AF_INET, .sin_port = htons(atoi(a[1]))};
              inet_pton(AF_INET, "127.0.0.1", &to.sin_addr);
              if (connect(s, (void *)&to, sizeof to)) { printf("no"); return 1; }
              char out[1024]; snprintf(out, sizeof out, "GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n", a[2], a[3]);
              write(s, out, strlen(out));
              char in[64] = {0}; read(s, in, 63);
              printf("%.3s", strlen(in) > 9 ? in + 9 : "---");
              return 0;
            }
            """#.write(to: source, atomically: true, encoding: .utf8)
        let (made, _) = try await netRun("/usr/bin/cc", ["-w", "-o", get.path, source.path])
        guard made == 0 else { return check(false, "The check's client is compiled") }
        let server = try NetServer(size: 5_000)
        defer { server.stop() }
        let openReports = NetReports(), shutReports = NetReports()
        let open = try ChatNetwork(netSetup(openReports)), shut = try ChatNetwork(netSetup(shutReports))
        defer { open.end(); shut.end() }
        let openChat = UUID(), shutChat = UUID()
        shutReports.blocked.withLock { _ = $0.insert(shutChat) }
        let host = "\(netHost):\(server.port)", url = "http://\(host)", profile = temp.appendingPathComponent("block.sb")
        try NetworkBlock.profile(sockets: []).write(to: profile, atomically: true, encoding: .utf8)
        let fenced = "\(NetworkBlock.sandbox) -f '\(profile.path)' "
        let waiting = Task { try await netChat("/bin/sleep 8", environment: open.harnessEnvironment(), started: { open.begin(chat: openChat, leader: $0) }) }
        try await Task.sleep(for: .milliseconds(400))
        let begin = { (leader: ProcessEntry) in shut.begin(chat: shutChat, leader: leader) }
        let away = temp.appendingPathComponent("away.txt"), daemon = temp.appendingPathComponent("daemon.txt")
        let (_, own) = try await netChat(fenced + "'\(get.path)' \(shut.port) \(url)/a \(host)", environment: shut.harnessEnvironment(), started: begin)
        let (_, plain) = try await netChat(fenced + "'\(get.path)' \(open.port) \(url)/b \(host)", environment: shut.harnessEnvironment(), started: begin)
        let (_, borrowed) = try await netChat("HTTPS_PROXY=\(open.address) " + fenced + "'\(get.path)' \(open.port) \(url)/c \(host)",
                                              environment: shut.harnessEnvironment(), started: begin)
        _ = try await netChat("HTTPS_PROXY=\(open.address) " + fenced + "'\(get.path)' \(open.port) \(url)/d \(host) '\(away.path)'",
                              environment: shut.harnessEnvironment(), started: begin)
        func read(_ url: URL) async -> String {
            _ = await until { (try? String(contentsOf: url, encoding: .utf8))?.isEmpty == false }
            return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
        let left = await read(away)
        check([own, plain, borrowed, left] == ["403", "403", "403", "403"] && server.requests == 0,
              "A blocked chat's program gets nothing by another chat's proxy, neither with that chat's variables nor out of its own chat's tree: \([own, plain, borrowed, left])")
        // The other chat's own program that went to the background is still served.
        _ = try await netRun(get.path, [String(open.port), url + "/e", host, daemon.path], environment: open.harnessEnvironment())
        let served = await read(daemon)
        check(served == "200" && server.requests == 1, "A server of the other chat's that went to the background still has its proxy: \(served)")
        check(!NetworkBlock.fenced(getpid()), "This program is in no sandbox")
        _ = try await waiting.value
    }
}
