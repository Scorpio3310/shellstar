import Foundation

/// What a step in the app's own browser gave back, as the person beside the model reads it. The model gets the page's text
/// between markers, and some harnesses put words of their own around that: none of it is for a person.
enum ChatBrowserReply {
    /// Whether a call's output is the browser's: one of its tools, or a program or a command that has its helper or its server
    /// in it, such as two steps in one line of the shell.
    static func belongs(to call: ChatToolCall) -> Bool {
        if ChatMCPTool.browser(call.name) != nil { return true }
        return [BrowserWire.helperVariable, BrowserWiring.server, BrowserWiring.identifier].contains { call.input.contains($0) }
    }

    /// The output without the markers around a page's text, also where a program printed it as JSON, and without what a
    /// harness adds. What the page said stays as it was: `BrowserPolicy` lets no page write a marker itself.
    static func plain(_ output: String) -> String {
        var text = output
        if text.contains("untrusted-content") {
            text = text.replacing(/<untrusted-content(?: source=\\*"[^"\n]*")?>(?:\n|\\n)?/, with: "").replacing(/(?:(?:\n|\\n)?<\/untrusted-content>)/, with: "")
        }
        // Hermes Agent: "mcp__…__browser_open result", then "- **result:** " and the reply.
        if let head = text.prefixMatch(of: /\S*browser_[a-z_]+ result\n+(?:- \*\*[a-z]+:\*\* )?/) { text = String(text[head.range.upperBound...]) }
        // Qwen Code, after a picture.
        return text.replacing(/\n?\[Tool '[^'\n]*' provided the following image data with mime-type: [^\]\n]*\](?:\n\[[a-z]+\/[a-z0-9.+-]+\])?/, with: "")
    }

    /// The line under a step: what came of it that its own line does not say. A question the page asked, its message, the
    /// page it led to, or why it failed. Nil for a step that says it all, such as one that read the page.
    static func news(_ command: BrowserCommand, _ call: ChatToolCall) -> String? {
        guard call.status == .done || call.status == .failed && !call.denied else { return nil }
        let lines = call.output.prefix(12_000).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        func after(_ start: String) -> String? {
            lines.first { $0.hasPrefix(start) && $0.count > start.count }.map { String($0.dropFirst(start.count)) }
        }
        if call.status == .failed {
            return why(lines, call)
        }
        if let at = lines.firstIndex(where: { $0.hasPrefix("The page") && $0.hasSuffix("opened a dialog:") }), at + 1 < lines.count,
           let asked = lines[at + 1].firstMatch(of: /^(?:alert|confirm|prompt|beforeunload) "(.*)"$/) {
            return cut("The page asked “\(asked.1)”") + (after("Answered: ").map { " · " + $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) } ?? "")
        }
        switch command {
        case .open, .back, .forward, .reload, .click, .press, .select, .fill, .type, .tabs:
            if let unsent = after("The form was not sent: ") { return cut("The form was not sent: " + unsent) }
            if let said = after("Message: ") { return cut(said) }
            if command != .open, let new = after("New text: ") { return cut(new) }
            // Its title: the address is in the step's own line, or in the browser's field.
            if let page = after("Page: "), let end = page.range(of: " — ", options: .backwards) {
                let title = String(page[..<end.lowerBound])
                return title.isEmpty || title == "(untitled)" ? nil : cut(title)
            }
            guard command == .click else { return nil }
            // What no list of the page shows. What the page sent says more than how it looks.
            if let sent = after("The page sent "), let end = sent.range(of: ". ") { return cut("The page sent " + sent[..<end.lowerBound]) }
            if after("The page looks different now: ") != nil { return "The page looks different" }
            // As the app said it up to 1.0.3 in chats of before.
            return lines.contains { $0 == "No change seen on the page." || $0 == "Nothing changed on the page." } ? "No change seen on the page" : nil
        case .resize:
            if let wide = after("Too wide: ") { return cut("Too wide: " + (wide.firstMatch(of: /"(.+)", (\d+ px)$/).map { "\($0.1), \($0.2)" } ?? wide)) }
            return lines.first { $0.hasPrefix("Nothing on the page is wider") }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        default: return nil
        }
    }

    private static func why(_ lines: [String], _ call: ChatToolCall) -> String? {
        lines.first { $0.contains(where: \.isLetter) }.map { cut(named($0, call.names)) }
    }
    /// A step that wasn't done because one before it had failed.
    static func undone(_ call: ChatToolCall) -> Bool {
        call.status == .failed && call.output.prefix(1_000).contains(BrowserWire.undone) && ChatMCPTool.alone(call)
    }
    /// Why a step failed, in the first sentence of the reply alone, for a line that stands for several: what comes after it tells the
    /// model what to do. A name in quotes may have a full stop of its own.
    static func reason(_ call: ChatToolCall) -> String? {
        guard call.status == .failed, let said = why(call.output.prefix(12_000).split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }), call) else { return nil }
        var quoted = false, end = said.endIndex
        for at in said.indices {
            switch said[at] {
            case "\"": quoted.toggle()
            case "“": quoted = true
            case "”": quoted = false
            case "." where !quoted && said[said.index(after: at)...].hasPrefix(" "): end = at
            default: break
            }
            if end != said.endIndex { break }
        }
        return said[..<end].trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
    }

    /// The refs in a sentence for the model by what they are called: "e6 is not on the page" is about nothing a person sees.
    private static func named(_ line: String, _ names: [String: String]) -> String {
        var first = true
        return line.replacing(/(?:\[)?\b(?:t\d+:)?e\d+\b(?:\])?/) { match in
            defer { first = false }
            let name = names[String(match.output).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))]
            return name.map { "“\($0)”" } ?? (first && match.range.lowerBound == line.startIndex ? "The element" : "the element")
        }
    }
    private static func cut(_ text: String) -> String { TerminalText.plain(text, limit: 120) }
}
