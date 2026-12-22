import Foundation

/// What stands at the head of a Markdown file of OpenCode's between two lines of "---", as far as an agent's rules go:
/// keys with a word, a list or keys of their own under them. It is YAML, of which this reads the forms that rules are
/// written in. A value in another form is left out, and with it a rule: the tool then asks.
enum OpenCodeHead {
    typealias Member = OrderedJSON.Member
    private struct Line { var indent: Int, text: String }

    /// Nil where there is no such head, or one that is not made of keys.
    static func members(_ text: String) -> [Member]? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return nil }
        let kept = lines[1 ..< end].compactMap { line -> Line? in
            let words = line.trimmingCharacters(in: .whitespaces)
            guard !words.isEmpty, !words.hasPrefix("#") else { return nil }
            return Line(indent: line.prefix { $0 == " " }.count, text: words)
        }
        var index = 0
        guard let first = kept.first, let found = map(kept, &index, first.indent), index == kept.count else { return kept.isEmpty ? [] : nil }
        return found
    }

    private static func map(_ lines: [Line], _ index: inout Int, _ indent: Int) -> [Member]? {
        var found: [Member] = []
        while index < lines.count, lines[index].indent == indent, !item(lines[index].text) {
            guard let (key, rest) = split(lines[index].text) else { return nil }
            index += 1
            guard let value = value(rest, lines, &index, indent) else { return nil }
            found[member: key] = value
        }
        return found.isEmpty ? nil : found
    }

    /// What stands after a key: on its line, or in the lines under it, which stand further in.
    private static func value(_ rest: String, _ lines: [Line], _ index: inout Int, _ indent: Int) -> OrderedJSON? {
        if rest.isEmpty {
            guard index < lines.count else { return .literal("null") }
            if item(lines[index].text), lines[index].indent >= indent { return list(lines, &index, lines[index].indent) }
            guard lines[index].indent > indent else { return .literal("null") }
            return map(lines, &index, lines[index].indent).map(OrderedJSON.object)
        }
        // The rest of a text that goes on in the lines under it.
        while index < lines.count, lines[index].indent > indent { index += 1 }
        return scalar(rest)
    }

    private static func item(_ text: String) -> Bool { text == "-" || text.hasPrefix("- ") }

    private static func list(_ lines: [Line], _ index: inout Int, _ indent: Int) -> OrderedJSON? {
        var items: [OrderedJSON] = []
        while index < lines.count, lines[index].indent == indent, item(lines[index].text) {
            let words = String(lines[index].text.dropFirst()), inner = words.trimmingCharacters(in: .whitespaces)
            // The item's first key stands beside its dash, and its others under that one.
            let place = indent + 1 + (words.count - words.drop { $0 == " " }.count)
            guard split(inner) != nil else {
                index += 1
                items.append(scalar(inner))
                continue
            }
            var rest = lines
            rest[index] = Line(indent: place, text: inner)
            guard let members = map(rest, &index, place) else { return nil }
            items.append(.object(members))
        }
        return .array(items)
    }

    /// A line's key and what stands after its colon.
    private static func split(_ text: String) -> (String, String)? {
        if let quote = text.first, quote == "\"" || quote == "'" {
            guard let end = text.dropFirst().firstIndex(of: quote) else { return nil }
            let after = text[text.index(after: end)...].drop { $0 == " " }
            guard after.first == ":" else { return nil }
            return (String(text[text.index(after: text.startIndex) ..< end]), plain(String(after.dropFirst())))
        }
        if text.hasPrefix("{") || text.hasPrefix("[") { return nil }
        if let colon = text.range(of: ": ") { return (String(text[..<colon.lowerBound]), plain(String(text[colon.upperBound...]))) }
        return text.hasSuffix(":") ? (String(text.dropLast()), "") : nil
    }

    /// Without the space around it and a comment after it.
    private static func plain(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { return "" }
        if let quote = text.first, quote == "\"" || quote == "'" { return text }
        return (text.range(of: " #").map { String(text[..<$0.lowerBound]) } ?? text).trimmingCharacters(in: .whitespaces)
    }

    private static func scalar(_ text: String) -> OrderedJSON {
        if text.hasPrefix("\"") || text.hasPrefix("{") || text.hasPrefix("[") { return OrderedJSON.parse(text) ?? .literal("null") }
        if text.hasPrefix("'"), let end = text.dropFirst().lastIndex(of: "'") {
            return .string(text[text.index(after: text.startIndex) ..< end].replacingOccurrences(of: "''", with: "'"))
        }
        return ["true", "false", "null"].contains(text) ? .literal(text) : .string(text)
    }
}
