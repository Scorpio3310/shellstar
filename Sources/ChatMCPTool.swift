import Foundation

/// An MCP server's tool in the Chat view's words, the same for every harness: a row's verb and what follows it.
///
/// The app's own browser tools read as the browser pane's steps do ("Clicked Add Mug to Cart", "Opened
/// 127.0.0.1:5173/products"). Any other tool says its name once, then its server, then the argument that tells most.
/// Each engine names such a tool `mcp__server__tool` (`name(server:tool:)`), as Claude Code does.
enum ChatMCPTool {
    struct Words: Equatable {
        var verb: String
        var title: String
    }

    /// `mcp__server__tool`: a tool's name in the transcript.
    static func name(server: String, tool: String) -> String { "mcp__\(server)__\(tool)" }

    /// The server and the tool of a name. The app's own browser is known in the other spellings harnesses have for a
    /// server's tools too, such as OpenCode's `shellstar-browser_browser_click`.
    static func parts(_ name: String) -> (server: String, tool: String)? {
        let parts = name.components(separatedBy: "__")
        if parts.count >= 3, parts[0] == "mcp", !parts[1].isEmpty {
            let tool = parts[2...].joined(separator: "__")
            return tool.isEmpty ? nil : (parts[1], tool)
        }
        let mark = "_" + BrowserWire.toolPrefix
        for server in own where name.hasPrefix(server) {
            let rest = name.dropFirst(server.count)
            if rest.hasPrefix(mark) || rest.dropFirst().hasPrefix(BrowserWire.toolPrefix), let start = rest.range(of: BrowserWire.toolPrefix)?.lowerBound {
                return (server, String(rest[start...]))
            }
        }
        return nil
    }

    /// The names the app gives its own browser's server (see `BrowserWiring`).
    static let own = [BrowserWiring.server, BrowserWiring.identifier]

    /// The browser command a tool is, when it is one of the app's own.
    static func browser(_ name: String) -> BrowserCommand? {
        guard let (server, tool) = parts(name), own.contains(server), tool.hasPrefix(BrowserWire.toolPrefix) else { return nil }
        return BrowserCommand(rawValue: String(tool.dropFirst(BrowserWire.toolPrefix.count)))
    }

    /// The words of a call's row. Nil for a tool that is no MCP server's.
    static func words(_ call: ChatToolCall) -> Words? {
        // One that waits, was refused or failed did not do what it names.
        let stage: Stage = call.denied || call.status == .pending || call.status == .failed || call.status == .cancelled ? .asked
            : call.status == .running ? .running : .done
        return words(call.name, input: call.arguments, output: call.output, stage: stage)
    }

    enum Stage { case asked, running, done }

    static func words(_ name: String, input: [String: Any]?, output: String = "", stage: Stage = .done) -> Words? {
        guard let (server, tool) = parts(name) else { return nil }
        if let command = browser(name) { return step(command, input ?? [:], output, stage) }
        return Words(verb: line(tool), title: [line(server), input.flatMap(telling)].compactMap { $0 }.joined(separator: " · "))
    }

    /// One line about a call for a row that has no room for its server apart, and for an approval's card: "Click e12 in
    /// the browser", "create_issue (github)".
    static func summary(_ name: String, input: [String: Any]?) -> String? {
        guard let (server, tool) = parts(name) else { return nil }
        guard let command = browser(name) else { return "\(line(tool)) (\(line(server)))" }
        let words = step(command, input ?? [:], "", .asked)
        return (words.verb + " " + words.title).trimmingCharacters(in: .whitespaces) + " in the browser"
    }

    // MARK: The browser's steps

    private static func step(_ command: BrowserCommand, _ input: [String: Any], _ output: String, _ stage: Stage) -> Words {
        func text(_ key: String) -> String? { (input[key] as? String).flatMap { $0.isEmpty ? nil : line($0, 80) } }
        /// The element a call is about: by its name once the reply says it, else by its ref.
        func element() -> String? { text("ref").map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 } }
        func said(_ base: String, _ running: String, _ done: String, _ title: String? = nil) -> Words {
            Words(verb: stage == .asked ? base : stage == .running ? running : done, title: title ?? "")
        }
        func page() -> String? { text("url").map { address($0) } }
        switch command {
        case .open: return said("Open", "Opening", "Opened", page())
        case .back: return said("Go back", "Going back", "Went back")
        case .forward: return said("Go forward", "Going forward", "Went forward")
        case .reload: return said("Reload", "Reloading", "Reloaded", "the page")
        case .click:
            let point = (input["x"] as? NSNumber).flatMap { x in (input["y"] as? NSNumber).map { "at \(x.intValue), \($0.intValue)" } }
            return said("Click", "Clicking", "Clicked", clicked(output) ?? element() ?? point)
        case .fill:
            // A form: the fields by name. What goes into them may be a password.
            if let fields = input["fields"] as? [String: Any], !fields.isEmpty {
                return said("Fill", "Filling", "Filled", line(fields.keys.sorted().joined(separator: ", "), 80))
            }
            let clears = (input["text"] as? String)?.isEmpty == true
            return clears ? said("Clear", "Clearing", "Cleared", element()) : said("Fill", "Filling", "Filled", element())
        // What was typed may be a password's: its length says enough, as in the browser pane.
        case .type:
            let count = (input["text"] as? String)?.count ?? 0
            let what = count == 0 ? "text" : count == 1 ? "1 character" : "\(count) characters"
            return said("Type", "Typing", "Typed", what + (element().map { " into \($0)" } ?? ""))
        case .press: return said("Press", "Pressing", "Pressed", text("key"))
        case .select:
            let choice = text("value")
            return said("Choose", "Choosing", "Chose", choice.map { $0 + (element().map { " in \($0)" } ?? "") } ?? element())
        case .scroll: return said("Scroll", "Scrolling", "Scrolled", element().map { "to \($0)" } ?? text("direction") ?? "down")
        case .find:
            let what = text("text") ?? text("name") ?? text("role")
            return said("Look for", "Looking for", "Looked for", what ?? "elements")
        case .wait:
            if let what = text("text") ?? element() ?? page() { return said("Wait for", "Waiting for", "Waited for", what) }
            return said("Wait", "Waiting", "Waited", (input["timeout"] as? NSNumber).map { "\($0) s" })
        case .snapshot: return said("Read", "Reading", "Read", "the page’s controls")
        case .text: return said("Read", "Reading", "Read", "the text")
        case .console: return said("Read", "Reading", "Read", "the console")
        case .network: return said("Read", "Reading", "Read", "the requests")
        case .status: return said("Look at", "Looking at", "Looked at", "the browser")
        case .screenshot: return said("Take", "Taking", "Took", "a screenshot")
        case .eval: return said("Run", "Running", "Ran", "a script")
        case .clearData: return said("Clear", "Clearing", "Cleared", "website data" + (text("site").map { " of \(address($0))" } ?? ""))
        case .resize:
            let size = (input["width"] as? NSNumber).flatMap { width in (input["height"] as? NSNumber).map { "\(width) × \($0)" } }
            return said("Resize", "Resizing", "Resized", "the page" + ((text("device") ?? size).map { " to \($0)" } ?? ""))
        case .show: return said("Show", "Showing", "Showed", "the browser")
        case .tabs:
            switch text("action") {
            case "new": return said("Open", "Opening", "Opened", "a new tab" + (page().map { " at \($0)" } ?? ""))
            case "select": return said("Switch", "Switching", "Switched", "to " + (text("tab") ?? "a tab"))
            case "close": return said("Close", "Closing", "Closed", text("tab") ?? "a tab")
            default: return said("Look at", "Looking at", "Looked at", "the tabs")
            }
        }
    }

    /// The name of the element that was clicked, from the browser's reply: `Clicked: button "Add Mug to Cart" [e12]`. It is
    /// the page's own text: shown as it is, on one line.
    private static func clicked(_ output: String) -> String? {
        for line in output.split(separator: "\n", maxSplits: 24, omittingEmptySubsequences: true) {
            guard let match = line.firstMatch(of: /^Clicked: [^"]*"(.+)" \[[^\]\s]+\]\s*$/) else { continue }
            let name = self.line(String(match.1), 60)
            return name.isEmpty ? nil : name
        }
        return nil
    }

    /// A page's address as the browser's steps say it.
    private static func address(_ text: String) -> String {
        guard let url = URL(string: text), url.scheme != nil, url.host() != nil || url.isFileURL else { return text }
        return BrowserHub.display(url)
    }

    // MARK: Other servers' tools

    /// The argument that says most of a call: by the names servers give what a tool is about, else the only text there
    /// is. A value that may be a secret, by its name, is never it.
    static func telling(_ input: [String: Any]) -> String? {
        func value(_ key: String) -> String? {
            let found = switch input[key] {
            case let text as String: line(text, 120)
            case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID(): number.stringValue
            default: ""
            }
            return found.isEmpty ? nil : found
        }
        for key in ["query", "q", "search", "pattern", "url", "uri", "path", "file_path", "filePath", "file", "command", "title", "name",
                    "subject", "question", "prompt", "message", "text", "libraryName", "topic", "issue_number", "id"] {
            if let found = value(key) { return found }
        }
        let texts = input.keys.sorted().filter { input[$0] is String && !secret($0) }.compactMap(value)
        return texts.count == 1 ? texts[0] : nil
    }
    private static func secret(_ key: String) -> Bool {
        let key = key.lowercased()
        return ["token", "secret", "password", "passwd", "key", "credential", "auth", "cookie"].contains { key.contains($0) }
    }

    private static func line(_ text: String, _ limit: Int = 80) -> String { TerminalText.plain(text, limit: limit) }
}
