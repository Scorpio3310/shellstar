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
    /// server's tools too: OpenCode's `shellstar-browser_browser_click`, Copilot CLI's with a dash, Goose's with two
    /// underscores, Oh My Pi's `mcp__shellstar_browser_browser_click`, and Hermes Agent's own name around the server's.
    static func parts(_ name: String) -> (server: String, tool: String)? {
        let parts = name.components(separatedBy: "__")
        if parts.count >= 3, parts[0] == "mcp", !parts[1].isEmpty {
            let tool = parts[2...].joined(separator: "__")
            return tool.isEmpty ? nil : (parts[1], tool)
        }
        // The app's extension for Pi and Oh My Pi registers them itself (see `BrowserExtension`).
        if name.hasPrefix(BrowserExtension.prefix + BrowserWire.toolPrefix) { return (BrowserWiring.server, String(name.dropFirst(BrowserExtension.prefix.count))) }
        let bare = name.hasPrefix("mcp__") ? name.dropFirst(5) : name[...]
        for server in own where bare.hasPrefix(server) {
            let rest = bare.dropFirst(server.count), tool = rest.drop { !$0.isLetter && !$0.isNumber }
            guard tool.count < rest.count else { continue }
            if tool.hasPrefix(BrowserWire.toolPrefix) { return (server, String(tool)) }
            // A step of a subagent of Goose's has only its title: "shellstar-browser: browser open · http://…".
            if rest.hasPrefix(": browser "), let words = tool.components(separatedBy: " · ").first {
                return (server, words.replacingOccurrences(of: " ", with: "_"))
            }
        }
        return nil
    }

    /// Another server's name, as a call's row says it, for the line of several steps: "used figma 6 times". Also in the spelling
    /// `server__tool`, which Goose has. Nil for a harness's own tool, and where the name doesn't say.
    static func server(_ name: String) -> String? {
        guard !ChatToolWords.known(name) else { return nil }
        if let server = parts(name)?.server { return line(server) }
        guard let joint = name.range(of: "__"), joint.lowerBound > name.startIndex, name[..<joint.lowerBound] != "mcp" else { return nil }
        return line(String(name[..<joint.lowerBound]))
    }

    /// The names the app gives its own browser's server (see `BrowserWiring`).
    static let own = [BrowserWiring.server, BrowserWiring.identifier]

    /// The browser command a tool is, when it is one of the app's own. Hermes Agent names a session's server
    /// `editor_shellstar_browser_02874d31`, and says a call's argument after its name (`browser_fill: Ada`).
    static func browser(_ name: String) -> BrowserCommand? {
        guard let (server, tool) = parts(name), own.contains(server) || server.hasPrefix("editor_" + BrowserWiring.identifier),
              tool.hasPrefix(BrowserWire.toolPrefix) else { return nil }
        return BrowserCommand(rawValue: String(tool.dropFirst(BrowserWire.toolPrefix.count).prefix { $0.isLetter || $0 == "_" }))
    }
    /// The same, with its arguments, also where the step is a command for the harness's shell: the helper's, which the
    /// skill teaches, or one of those that Oh My Pi makes of a server's tools. Only a command that is this one step.
    static func browser(_ name: String, input: [String: Any]?) -> (command: BrowserCommand, input: [String: Any])? {
        if let command = browser(name) { return (command, input ?? [:]) }
        guard let line = (input?["command"] ?? input?["cmd"]) as? String else { return nil }
        return BrowserStepCommand.parse(line)
    }

    /// The steps in the app's own browser that a call is, for its row: a tool's one, or those of a command for the shell, which
    /// may be several and may shorten what they say (`ChatShellWords`). Empty for any other call. `folder`: the chat's. A call
    /// that waits for the person or was refused is said as it was written, but for one that is a plain step.
    static func steps(_ call: ChatToolCall, folder: String? = nil) -> [(command: BrowserCommand, input: [String: Any])] {
        if let command = browser(call.name) { return [(command, call.arguments ?? [:])] }
        guard [call.input, call.title].contains(where: { $0.contains(BrowserWire.helperVariable) || $0.contains("shellstar") }) else { return [] }
        let arguments = call.arguments, given = (arguments?["command"] ?? arguments?["cmd"]) as? String
        if let given, let step = BrowserStepCommand.parse(given) { return [step] }
        guard call.kind == .execute, call.status != .pending || call.inputState == .streaming, !call.denied, !call.unanswered else { return [] }
        if let given, let steps = ChatShellWords.steps(given, folder: folder) { return steps }
        // Codex gives the command inside the shell that runs it, and as it was written for a title. One that was cut may go on
        // with anything.
        guard given == nil || given?.hasPrefix("/bin/") == true, !call.title.hasSuffix("…") else { return [] }
        return ChatShellWords.steps(ChatShellWords.bare(call.title, tool: call.name), folder: folder) ?? []
    }

    /// What a call does in the browser and to what, to know whether a later one is the same again: the action, and the element by its
    /// name or the page by its address, without what is typed or chosen there. The first is the call's own. The other, where there is
    /// one, is the same without what stands beside its element: a name that several have is said again as one of them. Nil for any
    /// call that is no step in the browser.
    static func deeds(_ call: ChatToolCall) -> [String]? {
        let steps = steps(call)
        guard !steps.isEmpty else { return nil }
        func deed(_ short: Bool) -> String {
            steps.map { command, input in
                func element(_ ref: String) -> String {
                    guard BrowserHub.isRef(ref) else { return ref }
                    let name = call.names[key(ref)] ?? told(call.output, key(ref)) ?? key(ref)
                    return short ? name.range(of: ", beside ").map { String(name[..<$0.lowerBound]) } ?? name : name
                }
                var parts = [command.rawValue]
                if let fields = input["fields"] as? [String: Any], !fields.isEmpty { parts += fields.keys.map(element).sorted() }
                for name in ["ref", "scope"] { if let ref = input[name] as? String { parts.append(element(ref)) } }
                // What is typed, or chosen from a list, is no part of where.
                let other = ["how", "url", "x", "y", "key", "name", "role", "find", "to", "action", "expression", "site", "device", "width", "height"]
                    + (command == .wait || command == .find ? ["text"] : []) + (command == .tabs ? ["tab"] : [])
                for name in other { if let value = input[name] { parts.append(name + " \(value)") } }
                return parts.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
            }.joined(separator: "\n\n")
        }
        let own = deed(false), short = deed(true)
        return own == short ? [own] : [own, short]
    }

    /// Whether a call is one step in the browser and nothing besides. Only then is what it gave back the browser's own word: in a
    /// longer command anything before the step can print what looks like it, and name another element than was clicked.
    static func alone(_ call: ChatToolCall) -> Bool {
        if browser(call.name) != nil { return true }
        let arguments = call.arguments
        if let given = (arguments?["command"] ?? arguments?["cmd"]) as? String { return BrowserStepCommand.parse(ChatShellWords.unwrapped(given)) != nil }
        return !call.title.hasSuffix("…") && BrowserStepCommand.parse(ChatShellWords.bare(call.title, tool: call.name)) != nil
    }

    /// Whether a call is a step in the app's own browser for certain, which Use Browser Tools Without Asking lets through. Its
    /// name may be a title that the model had a part in, so its arguments have to be that tool's and no others, as a shell's
    /// command is not; and one without arguments has to be named as the tool and nothing after it.
    static func certain(_ name: String, input: [String: Any]?) -> Bool {
        if let line = input?["command"] ?? input?["cmd"] { return (line as? String).map { BrowserStepCommand.parse($0, given: true) != nil } ?? false }
        guard let command = browser(name), let tool = BrowserTool.all.first(where: { $0.command == command }) else { return false }
        guard let input else { return parts(name)?.tool == BrowserWire.toolPrefix + command.rawValue && !name.contains("·") }
        return input.keys.allSatisfy { key in tool.parameters.contains { $0.name == key } }
    }

    /// The words of a call's row. Nil for a tool that is no MCP server's.
    static func words(_ call: ChatToolCall, folder: String? = nil) -> Words? {
        // One that waits, was refused or failed did not do what it names.
        let stage: Stage = call.denied || call.status == .pending || call.status == .failed || call.status == .cancelled ? .asked
            : call.status == .running ? .running : .done
        let steps = steps(call, folder: folder)
        if steps.count > 1 { return Words(verb: stage == .running ? "Using" : stage == .done ? "Used" : "Use", title: "the browser: \(steps.count) steps") }
        if let only = steps.first { return step(only.command, only.input, alone(call) ? call.output : "", stage, call.names) }
        return words(call.name, input: call.arguments, output: call.output, stage: stage, names: call.names)
    }

    enum Stage { case asked, running, done }

    static func words(_ name: String, input: [String: Any]?, output: String = "", stage: Stage = .done, names: [String: String] = [:]) -> Words? {
        if let (command, input) = browser(name, input: input) { return step(command, input, output, stage, names) }
        guard let (server, tool) = parts(name) else { return nil }
        return Words(verb: line(tool), title: [line(server), input.flatMap(telling)].compactMap { $0 }.joined(separator: " · "))
    }

    /// One line about a call for a row that has no room for its server apart, and for an approval's card: "Click e12 in
    /// the browser", "create_issue (github)".
    static func summary(_ name: String, input: [String: Any]?) -> String? {
        guard let (server, tool) = parts(name) else { return nil }
        return step(name, input: input) ?? "\(line(tool)) (\(line(server)))"
    }
    /// The same for a step of the app's own browser alone, however the harness takes it.
    /// `names`: what its refs are called, in quotes here, as a card's words are the app's and a name is the page's.
    static func step(_ name: String, input: [String: Any]?, names: [String: String] = [:]) -> String? {
        guard let (command, input) = browser(name, input: input) else { return nil }
        let words = step(command, input, "", .asked, names.mapValues { "“" + $0.replacing(/[“”"]/, with: "'") + "”" })
        return (words.verb + " " + words.title).trimmingCharacters(in: .whitespaces) + " in the browser"
    }

    /// The refs and tabs that a call names, whose names the browser knows. Empty for any other call.
    static func refs(_ call: ChatToolCall, folder: String? = nil) -> [String] {
        steps(call, folder: folder).flatMap { command, input -> [String] in
            if command == .tabs { return (input["tab"] as? String).map { [$0] } ?? [] }
            return ([input["ref"] as? String].compactMap { $0 } + ((input["fields"] as? [String: Any])?.keys.sorted() ?? [])).filter(BrowserHub.isRef).map(key)
        }
    }
    /// A ref as the names are kept by: `@e12` and `[e12]` are `e12`.
    static func key(_ ref: String) -> String {
        let part = BrowserHub.split(ref)
        return part.tab.map { $0 + ":" + part.ref } ?? part.ref
    }
    /// An element's name as a step says it, with what stands beside it where others have the name too.
    static func name(_ name: String, beside: String?) -> String? {
        let name = line(name, 60), beside = beside.map { line($0, 60) } ?? ""
        return name.isEmpty ? nil : beside.isEmpty ? name : name + ", beside " + beside
    }

    // MARK: The browser's steps

    private static func step(_ command: BrowserCommand, _ input: [String: Any], _ output: String, _ stage: Stage, _ names: [String: String]) -> Words {
        func text(_ key: String) -> String? { (input[key] as? String).flatMap { $0.isEmpty ? nil : line($0, 80) } }
        /// The element a call is about, by its name: the one the agent gave, the one the browser knows its ref by, or the
        /// reply's. `other` where nobody knows it: a ref is for the model alone.
        func element(_ other: String = "an element") -> String? {
            text("ref").map { BrowserHub.isRef($0) ? names[key($0)] ?? told(output, key($0)) ?? other : $0 }
        }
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
            // Of one that nobody knows the name of, a row says where it was: "Clicked in the browser".
            let how = text("how").flatMap { BrowserClick(rawValue: $0.lowercased()) } ?? .plain
            let base = switch how { case .plain: "Click"; case .double: "Double-click"; case .right: "Right-click"; case .hover: "Point at" }
            return said(base, how.doing, how.done, (stage == .done ? clicked(output) : nil) ?? element(stage == .asked ? "an element" : "in the browser") ?? point)
        case .fill:
            // A form: the fields by name. What goes into them may be a password.
            if let fields = input["fields"] as? [String: Any], !fields.isEmpty {
                let known = fields.keys.sorted().compactMap { BrowserHub.isRef($0) ? names[key($0)] : $0 }, more = fields.count - known.count
                let rest = more == 0 ? [] : [known.isEmpty ? (more == 1 ? "a field" : "\(more) fields") : "\(more) more"]
                return said("Fill", "Filling", "Filled", line((known + rest).joined(separator: ", "), 80))
            }
            let clears = (input["text"] as? String)?.isEmpty == true
            return clears ? said("Clear", "Clearing", "Cleared", element("a field")) : said("Fill", "Filling", "Filled", element("a field"))
        // What was typed may be a password's: its length says enough, as in the browser pane.
        case .type:
            let count = (input["text"] as? String)?.count ?? 0
            let what = count == 0 ? "text" : count == 1 ? "1 character" : "\(count) characters"
            return said("Type", "Typing", "Typed", what + (element("a field").map { " into \($0)" } ?? ""))
        case .press: return said("Press", "Pressing", "Pressed", text("key"))
        case .select:
            let choice = text("value")
            return said("Choose", "Choosing", "Chose", choice.map { $0 + (element("a list").map { " in \($0)" } ?? "") } ?? element("a list"))
        case .scroll: return said("Scroll", "Scrolling", "Scrolled", element().map { "to \($0)" } ?? text("to").map { goal in BrowserHub.reached(goal, stage == .done ? output : "", named: "\u{201C}\(goal)\u{201D}") } ?? text("direction") ?? "down")
        case .find:
            let what = text("text") ?? text("name") ?? text("role").map { kinds[$0.lowercased()] ?? "elements" }
            return said("Look for", "Looking for", "Looked for", what ?? "elements")
        case .wait:
            // The page's words in quotation marks: "Wait for nothing" would be a sentence.
            if let what = text("text").map({ "\u{201C}\($0)\u{201D}" }) ?? element() ?? page() { return said("Wait for", "Waiting for", "Waited for", what) }
            return said("Wait", "Waiting", "Waited", (input["timeout"] as? NSNumber).map { "up to \($0) s" })
        case .snapshot: return said("Read", "Reading", "Read", "the page’s controls")
        case .text: return said("Read", "Reading", "Read", "the page’s text")
        case .console: return said("Read", "Reading", "Read", "the page’s console")
        case .network: return said("Read", "Reading", "Read", "the page’s requests")
        case .status: return said("Look at", "Looking at", "Looked at", "the browser")
        case .screenshot: return said("Take", "Taking", "Took", "a screenshot")
        case .eval: return said("Run", "Running", "Ran", "a script")
        case .clearData: return said("Clear", "Clearing", "Cleared", "website data" + (text("site").map { " of \(address($0))" } ?? ""))
        case .resize:
            let size = (input["width"] as? NSNumber).flatMap { width in (input["height"] as? NSNumber).map { "\(width) × \($0)" } }
            let device = text("device").map { $0 == "fit" ? "the pane’s size" : "a \($0)’s size" }
            return said("Resize", "Resizing", "Resized", "the page" + ((device ?? size).map { " to \($0)" } ?? ""))
        case .show: return said("Show", "Showing", "Showed", "the browser")
        case .tabs:
            switch text("action") {
            case "new": return said("Open", "Opening", "Opened", "a new tab" + (page().map { " at \($0)" } ?? ""))
            // `t2` stands nowhere in the browser: a tab goes by its page's title.
            case "select": return said("Switch", "Switching", "Switched", "to " + (text("tab").flatMap { names[$0] } ?? "another tab"))
            case "close": return said("Close", "Closing", "Closed", text("tab").flatMap { names[$0] } ?? "a tab")
            default: return said("Look at", "Looking at", "Looked at", "the tabs")
            }
        }
    }

    /// The kinds of element an agent looks for, as a person calls them.
    private static let kinds = ["button": "buttons", "link": "links", "textbox": "fields", "searchbox": "fields", "combobox": "lists", "checkbox": "checkboxes",
                                "radio": "options", "heading": "headings", "img": "pictures", "image": "pictures", "tab": "tabs", "dialog": "dialogs", "row": "rows"]

    /// The name of the element that was clicked, from the browser's reply: `Clicked: button "Add Mug to Cart" [e12]`, and
    /// what stands beside it where others have the name too. It is the page's own text: shown as it is, on one line.
    private static func clicked(_ output: String) -> String? {
        let lines = output.split(separator: "\n", maxSplits: 24, omittingEmptySubsequences: true)
        guard let at = lines.firstIndex(where: { line in BrowserClick.allCases.contains { line.hasPrefix($0.done + ": ") } }),
              let match = lines[at].firstMatch(of: /^[A-Z][a-z -]+: [^"]*"(.+)" \[[^\]\s]+\]\s*$/) else { return nil }
        let beside = at + 1 < lines.count ? lines[at + 1].firstMatch(of: /^It stands beside: "(.+)"\s*$/).map { String($0.1) } : nil
        return name(String(match.1), beside: beside)
    }
    /// The name that a reply has for a ref: `~ textbox "Email" = "ada@example.test" [e33]`. For a conversation from before, whose
    /// browser is gone.
    private static func told(_ output: String, _ ref: String) -> String? {
        for line in output.prefix(12_000).split(separator: "\n") where line.contains("[" + ref + "]") {
            guard let match = line.firstMatch(of: /^(?:[~+\-] |Filled: |Clicked: )?[A-Za-z ]+ "(.+?)"(?: = | \[)/) else { continue }
            return name(String(match.1), beside: nil)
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

/// A step in the browser as a command for a shell: `"$SHELLSTAR_BROWSER_HELPER" click e3`, as the app's skill teaches it, or Oh
/// My Pi's `mcp__shellstar_browser_browser_click e3`. The words go to the tool's parameters by the table that the helper reads.
///
/// Only a command that is one such step and nothing else: no second command, no redirection, nothing the shell would
/// run or fill in. Then its row can say the step, and Use Browser Tools Without Asking can let it through.
enum BrowserStepCommand {
    /// `given`: only by the variable the app gives the chat, not by a name that a program of the project's could have.
    static func parse(_ line: String, given: Bool = false) -> (command: BrowserCommand, input: [String: Any])? {
        guard line.count <= 20_000, line.contains(BrowserWire.helperVariable) || line.contains("shellstar"), let words = words(line),
              let first = words.first else { return nil }
        let rest: ArraySlice<String>, command: BrowserCommand
        if first == helper || !given && first == BrowserWiring.server {
            guard words.count > 1, let named = BrowserCommand(rawValue: words[1]) else { return nil }
            (command, rest) = (named, words[2...])
        } else if !given, first.hasPrefix("mcp__"), let named = ChatMCPTool.browser(first), first.hasSuffix(BrowserWire.toolPrefix + named.rawValue) {
            (command, rest) = (named, words[1...])
        } else { return nil }
        guard let tool = BrowserTool.all.first(where: { $0.command == command }) else { return nil }
        var input: [String: Any] = [:], positional = tool.positional[...], index = rest.startIndex
        while index < rest.endIndex {
            let word = rest[index]
            index += 1
            guard word.hasPrefix("--"), word.count > 2 else {
                guard let name = positional.popFirst() else { return nil }
                input[name] = value(word, tool, name)
                continue
            }
            // `--name value`, `--name=value`, or a switch alone.
            let cut = word.firstIndex(of: "="), name = String(word[word.index(word.startIndex, offsetBy: 2) ..< (cut ?? word.endIndex)])
            guard let parameter = tool.parameters.first(where: { $0.name == name }) else { return nil }
            if let cut { input[name] = value(String(word[word.index(after: cut)...]), tool, name) }
            else if parameter.type == "boolean", index == rest.endIndex || !["true", "false"].contains(rest[index]) { input[name] = true }
            else {
                guard index < rest.endIndex else { return nil }
                input[name] = value(rest[index], tool, name)
                index += 1
            }
        }
        return (command, input)
    }

    /// What the helper's variable reads as here, the one word that a shell fills in: nothing that a line can say itself.
    private static let helper = "\u{1}"

    private static func value(_ word: String, _ tool: BrowserTool, _ name: String) -> Any {
        switch tool.parameters.first(where: { $0.name == name })?.type {
        case "integer", "number": Double(word).map { NSNumber(value: $0) } ?? word
        case "boolean": word == "true"
        case "object": ChatToolCall.object(word) ?? word
        default: word
        }
    }

    /// The line's words as a shell cuts them, or nil for a line that is more than one plain command. It is read by Unicode
    /// scalars, as the shell reads bytes: a `;` with an accent on it, or a return with its line feed, is one Character here.
    static func words(_ line: String) -> [String]? {
        var words: [String] = [], word = String.UnicodeScalarView(), open = false, quote: Unicode.Scalar?
        var scalars = Array(line.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n")).unicodeScalars)[...]
        let name = Array(BrowserWire.helperVariable.unicodeScalars)
        func end() { if open || !word.isEmpty { words.append(String(word)); word = String.UnicodeScalarView(); open = false } }
        while let next = scalars.popFirst() {
            // A line break or another control character, also in quotes: more than one line is no plain step.
            guard next.value >= 0x20 && next.value != 0x7F || next == "\t" else { return nil }
            if quote == "'" {
                if next == "'" { quote = nil } else { word.append(next) }
                continue
            }
            switch next {
            case "\"": (quote, open) = (quote == nil ? "\"" : nil, true)
            case "'" where quote == nil: (quote, open) = ("'", true)
            case "\\":
                guard let escaped = scalars.popFirst(), escaped.value >= 0x20, escaped.value != 0x7F else { return nil }
                // In double quotes the backslash stays before anything but these.
                if quote != nil, !["\"", "\\", "$", "`"].contains(escaped) { word.append("\\") }
                word.append(escaped)
                open = true
            case "$":
                // The helper's variable, as the first word whole. Anything else the shell would fill in is not read here.
                guard words.isEmpty, word.isEmpty else { return nil }
                if scalars.starts(with: ["{"] + name + ["}"]) { scalars = scalars.dropFirst(name.count + 2) }
                else if scalars.starts(with: name) { scalars = scalars.dropFirst(name.count) } else { return nil }
                if let after = scalars.first, quote == nil ? ![" ", "\t"].contains(after) : after != "\"" { return nil }
                word.append(contentsOf: helper.unicodeScalars)
                open = true
            case "`": return nil
            case _ where quote == nil && ";&|<>()#".unicodeScalars.contains(next): return nil
            case " " where quote == nil, "\t" where quote == nil: end()
            default: word.append(next)
            }
        }
        guard quote == nil else { return nil }
        end()
        return words
    }
}
