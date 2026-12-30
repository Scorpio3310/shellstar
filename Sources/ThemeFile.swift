import AppKit

// A theme's file: what it says, what in it isn't right, and how it is written. It has values alone, colours, numbers and the names of fonts: nothing in it
// is run, fetched or opened, whoever it is from.

struct ThemeFile: Sendable {
    /// Something of the file that doesn't count, or not as it is written, in the words of Settings.
    struct Note: Equatable, Sendable {
        var line: Int, words: String
        var text: String { "Line \(line): \(words)" }
    }
    /// The theme's name, if it says one.
    var name: String?
    var values: ChatThemeValues
    var theme: ChatTheme
    var notes: [Note]
    /// Whether anything in it is a theme's at all.
    var known: Bool

    /// Larger than any theme: one with everything in it has 5 KB.
    static let most = 32 << 10
    static let version = 1
    static let schema = "https://raw.githubusercontent.com/Scorpio3310/shellstar/main/docs/theme.schema.json"
    /// The names of a group in a file. American ones are taken too.
    static let aliases = ["colours": ["colors"]]
    static let bases = ChatReading.allCases.filter { $0 != .own }

    /// Words for a line of the window: without breaks and signs that turn or hide what is around them.
    static func clean(_ text: String, most: Int = 60) -> String {
        // Marks on a letter are fine, but not a tower of them.
        var marks = 0
        let text = String(String.UnicodeScalarView(text.unicodeScalars.filter { marks = $0.properties.generalCategory == .nonspacingMark ? marks + 1 : 0; return marks <= 3 }))
        let plain = String(String.UnicodeScalarView(text.unicodeScalars.map { [.control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned].contains($0.properties.generalCategory) ? " " : $0 }))
        let words = plain.split(separator: " ").joined(separator: " ")
        return words.count > most ? words.prefix(most - 1).trimmingCharacters(in: .whitespaces) + "…" : words
    }

    // MARK: Read

    init(_ text: String) throws(ThemeJSON.Mistake) { self.init(try ThemeJSON(text)) }
    init(_ json: ThemeJSON) {
        var base = ChatReading.colour, given: [ChatThemePart: ChatThemeValues.Value] = [:], places: [ChatThemePart: Int] = [:], name: String?, notes: [Note] = [], known = false
        func note(_ line: Int, _ words: String) { notes.append(Note(line: line, words: words)) }
        /// Those that count: the last of two with one name.
        func counted(_ members: [ThemeJSON.Member], _ same: (String) -> String = { $0 }) -> [ThemeJSON.Member] {
            var seen: Set<String> = []
            return Array(members.reversed().filter { member in
                if seen.insert(same(member.key)).inserted { return true }
                note(member.line, "“\(Self.clean(member.key, most: 30))” is there twice. The last one counts.")
                return false
            }.reversed())
        }
        func named(_ key: String) -> String { Self.aliases.first { $0.value.contains(key) }?.key ?? key }
        for member in counted(json.members, named) {
            let key = named(member.key), line = member.line
            switch key {
            // For editors alone. Nothing here asks for it.
            case "$schema": continue
            case "version":
                guard case .number(let version) = member.item.value, version >= 1, version.rounded() == version else { note(line, "“version” needs the number \(Self.version)."); continue }
                if version > Double(Self.version) { note(line, "It was made for a newer Shellstar. What this one knows of it is used.") }
            case "name":
                guard case .text(let said) = member.item.value, case let own = Self.clean(said), !own.isEmpty else { note(line, "“name” needs a name in quotation marks."); continue }
                name = own
            case "base":
                let said: String? = if case .text(let said) = member.item.value { said.lowercased() } else { nil }
                guard let found = Self.bases.first(where: { $0.rawValue == (said == "color" ? "colour" : said) }) else { note(line, "“base” needs one of: \(Self.bases.map(\.rawValue).joined(separator: ", "))."); continue }
                (base, known) = (found, true)
            case _ where ChatThemePart.groups.contains(key):
                guard case .object(let members) = member.item.value else { note(line, "“\(key)” needs its values between “{” and “}”."); continue }
                for inner in counted(members) {
                    guard let part = ChatThemePart.named(inner.key, in: key) else { note(inner.line, Self.unknown(inner.key, in: key)); continue }
                    known = true
                    let (value, words) = Self.value(inner.item, for: part)
                    if let words { note(inner.line, words) }
                    if let value { (given[part], places[part]) = (value, inner.line) }
                }
            default:
                guard let part = ChatThemePart.named(key, in: nil) else { note(line, Self.unknown(member.key, in: nil)); continue }
                known = true
                let (value, words) = Self.value(member.item, for: part)
                if let words { note(line, words) }
                if let value { (given[part], places[part]) = (value, line) }
            }
        }
        // A pair may have one half alone: the other is the style's.
        let ready = ChatTheme.ready(base)
        for (part, half) in Self.halves(json) where given[part] != nil {
            guard case .pair(var pair) = given[part], case .pair(let own) = ready.written(part) else { continue }
            pair[dark: half] = own[dark: half]
            given[part] = .pair(pair)
        }
        let values = ChatThemeValues(base: base, given: given), theme = ChatTheme.own(values)
        for (part, dark) in theme.mended {
            note(places[part] ?? 1, dark ? "“\(part.name)” is too light for dark windows: the app’s own words couldn’t be read on it. The nearest that isn’t is used."
                                         : "“\(part.name)” is too dark for light windows: the app’s own words couldn’t be read on it. The nearest that isn’t is used.")
        }
        notes += Self.faint(values, theme, ready).map { Note(line: places[$0.part] ?? 1, words: $0.words) }
        (self.name, self.values, self.theme, self.known) = (name, values, theme, known)
        self.notes = notes.enumerated().sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }.map(\.element)
    }

    /// The name that a theme says it has.
    static func name(_ json: ThemeJSON) -> String? {
        guard case .text(let said) = json.members.last(where: { $0.key == "name" })?.item.value, case let own = clean(said), !own.isEmpty else { return nil }
        return own
    }
    /// The pairs with one half, and which is missing.
    private static func halves(_ json: ThemeJSON) -> [(ChatThemePart, Bool)] {
        json.members.flatMap { group -> [(ChatThemePart, Bool)] in
            guard case .object(let members) = group.item.value else { return [] }
            let name = aliases.first { $0.value.contains(group.key) }?.key ?? group.key
            return members.compactMap { member in
                guard case .object(let sides) = member.item.value, let part = ChatThemePart.named(member.key, in: name), case let keys = Set(sides.map(\.key)).intersection(["light", "dark"]), keys.count == 1 else { return nil }
                return (part, keys.contains("light"))
            }
        }
    }

    /// The words of a chat that are hard to read. The four with rows of their own in Settings say it there.
    private static func faint(_ values: ChatThemeValues, _ theme: ChatTheme, _ ready: ChatTheme) -> [(part: ChatThemePart, words: String)] {
        let rows = ChatInks.Part.allCases.map(\.named)
        guard case .pair(let output) = theme.written(.output) else { return [] }
        func weak(_ ink: ChatInks.Pair, on ground: ChatInks.Pair) -> String? {
            let weak = [false, true].filter { !ChatInks.reads(ink[dark: $0], dark: $0, on: ground) }
            return weak.isEmpty ? nil : (weak.count == 2 ? "light and in dark" : weak[0] ? "dark" : "light") + " windows."
        }
        func own(_ part: ChatThemePart) -> Bool { values.given[part].map { $0 != ready.written(part) } ?? false }
        let grounded = [(ChatThemePart.code, ChatThemePart.codeGround), (.bold, .boldGround)].compactMap { part, under -> (part: ChatThemePart, words: String)? in
            guard own(part) || own(under), case .pair(let ink) = theme.written(part), case .pair(let ground) = theme.written(under), let places = weak(ink, on: ground) else { return nil }
            return (own(part) ? part : under, "“\(part.name)” is hard to read on “\(under.name)” in " + places)
        }
        return grounded + ChatThemePart.allCases.compactMap { part in
            guard !rows.contains(part), part.isInk || part.group == "syntax", case .pair(let ink) = values.given[part], values.given[part] != ready.written(part) else { return nil }
            return weak(ink, on: part.isInk ? theme.page : output).map { (part, "“\(part.name)” is hard to read in " + $0) }
        }
    }

    private static func value(_ item: ThemeJSON.Item, for part: ChatThemePart) -> (ChatThemeValues.Value?, String?) {
        func said(_ range: ClosedRange<Double>) -> String { "from \(figure(range.lowerBound)) to \(figure(range.upperBound))" }
        func number(_ item: ThemeJSON.Item, _ range: ClosedRange<Double>, whole: Bool) -> (Double?, String?) {
            guard case .number(let value) = item.value else { return (nil, "“\(part.name)” needs a number \(said(range)).") }
            let kept = min(max(value, range.lowerBound), range.upperBound), rounded = whole ? kept.rounded() : (kept * 100).rounded() / 100
            return (rounded, kept == value ? nil : "“\(part.name)” goes \(said(range)), so \(figure(rounded)) is used.")
        }
        let word: String? = if case .text(let word) = item.value { word } else { nil }
        switch part.kind {
        case .font:
            guard let word, case let shown = clean(word, most: 40), !shown.isEmpty else { return (nil, "“\(part.name)” needs the name of a font in quotation marks.") }
            if let face = ChatFace(word) { return face.lettered ? (.face(face), nil) : (nil, "The font “\(shown)” has signs in place of letters. The style’s own is used.") }
            return (nil, "The font “\(shown)” isn’t installed here. The style’s own is used.")
        case .weight:
            guard let weight = word.flatMap({ ChatWeight(rawValue: $0.lowercased()) }) else { return (nil, "“\(part.name)” needs one of: \(ChatWeight.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return (.weight(weight), nil)
        case .sign:
            guard let sign = word.flatMap({ ChatSignKind(rawValue: $0.lowercased()) }) else { return (nil, "“\(part.name)” needs one of: \(ChatSignKind.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return (.sign(sign), nil)
        case .number(let range, let whole):
            let (value, words) = number(item, range, whole: whole)
            return (value.map { .number($0) }, words)
        case .numbers(let range, let most):
            // One number is for all of them.
            let items = if case .array(let items) = item.value { items } else { [item] }
            guard !items.isEmpty else { return (nil, "“\(part.name)” needs a number for each level, such as [1.2, 1.1, 1].") }
            let read = items.prefix(most).map { number($0, range, whole: false) }
            guard !read.contains(where: { $0.0 == nil }) else { return (nil, read.first { $0.0 == nil }?.1) }
            return (.numbers(read.compactMap(\.0)), read.compactMap(\.1).first ?? (items.count > most ? "“\(part.name)” has room for \(most) levels. The others don’t count." : nil))
        case .colour(let none):
            if word?.lowercased() == "auto" { return (nil, nil) }
            let empty: Bool = if case .word("null") = item.value { true } else { word?.lowercased() == "none" }
            if empty { return none ? (ChatThemeValues.Value.none, nil) : (nil, "“\(part.name)” can’t be left out. It needs a colour.") }
            if let word { return hex(word).map { (.pair(ChatInks.Pair(light: $0, dark: $0)), nil) } ?? (nil, "“\(clean(word, most: 30))” isn’t a colour. One is written as “#6236C9”.") }
            guard case .object(let sides) = item.value else { return (nil, "“\(part.name)” needs a colour such as “#6236C9”, or one for “light” and one for “dark”.") }
            var pair = ChatInks.Pair(light: 0, dark: 0), found = 0, words: String?
            for side in sides {
                guard ["light", "dark"].contains(side.key) else { words = words ?? unknown(side.key, among: ["light", "dark"]); continue }
                guard case .text(let word) = side.item.value, let colour = hex(word) else {
                    return (nil, "“\(side.key)” of “\(part.name)” needs a colour such as “#6236C9”.")
                }
                pair[dark: side.key == "dark"] = colour
                found += 1
            }
            return found == 0 ? (nil, words ?? "“\(part.name)” needs a colour for “light” and one for “dark”.") : (.pair(pair), words)
        }
    }
    static func hex(_ word: String) -> UInt32? {
        guard word.hasPrefix("#"), case let own = word.dropFirst(), own.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return own.count == 6 ? UInt32(own, radix: 16) : own.count == 3 ? UInt32(own.map { "\($0)\($0)" }.joined(), radix: 16) : nil
    }
    static func figure(_ number: Double) -> String { number == number.rounded() ? String(Int(number)) : String(number) }

    /// A name that isn't one, with the one that was meant, if that can be told.
    private static func unknown(_ key: String, in group: String?) -> String {
        let here = group.map { group in ChatThemePart.allCases.filter { $0.group == group }.map(\.name) } ?? ["version", "name", "base", ChatThemePart.headingSign.rawValue] + ChatThemePart.groups
        if let other = ChatThemePart.allCases.first(where: { $0.name.lowercased() == key.lowercased() && $0.group != group }) {
            return "“\(other.name)” belongs " + (other.group.map { "in “\($0)”." } ?? "outside of the groups.")
        }
        return unknown(key, among: here)
    }
    private static func unknown(_ key: String, among names: [String]) -> String {
        let near = names.map { ($0, far(Array($0.lowercased()), Array(key.lowercased().prefix(40)))) }.min { $0.1 < $1.1 }
        return "“\(clean(key, most: 30))” isn’t a name that counts here." + (near.map { $0.1 <= max(1, $0.0.count / 3) ? " Did you mean “\($0.0)”?" : "" } ?? "")
    }
    /// How many letters are otherwise.
    private static func far(_ one: [Character], _ other: [Character]) -> Int {
        var row = Array(0 ... other.count)
        for (at, letter) in one.enumerated() {
            var last = row[0]
            row[0] = at + 1
            for (column, own) in other.enumerated() { (last, row[column + 1]) = (row[column + 1], min(last + (letter == own ? 0 : 1), row[column] + 1, row[column + 1] + 1)) }
        }
        return row[other.count]
    }

    // MARK: Written

    /// A theme with every value there is, each with its name, so that one sees what can be changed.
    static func whole(_ theme: ChatTheme, name: String) -> String {
        var parts = ["  \"$schema\": \(ThemeJSON.quoted(schema)),\n  \"version\": \(version),\n  \"name\": \(ThemeJSON.quoted(name)),\n  \"base\": \"\(theme.base.rawValue)\""]
        for group in ChatThemePart.groups {
            let own = ChatThemePart.allCases.filter { $0.group == group }, wide = own.map(\.name.count).max() ?? 0
            parts.append("  \"\(group)\": {\n" + own.map { "    \"\($0.name)\": " + String(repeating: " ", count: wide - $0.name.count) + text($0, in: theme) }.joined(separator: ",\n") + "\n  }")
            if group == "spacing" { parts.append("  \"\(ChatThemePart.headingSign.rawValue)\": " + text(.headingSign, in: theme)) }
        }
        return "{\n" + parts.joined(separator: ",\n\n") + "\n}\n"
    }
    private static func text(_ part: ChatThemePart, in theme: ChatTheme) -> String {
        // These go with another colour until they have one of their own, also when that is changed in Settings.
        if [.title, .linkLine, .headingSignColour].contains(part), theme.values.given[part] == nil { return "\"auto\"" }
        return text(theme.values.given[part] ?? theme.written(part), part)
    }
    static func text(_ value: ChatThemeValues.Value, _ part: ChatThemePart) -> String {
        switch value {
        case .face(let face): ThemeJSON.quoted(face.name)
        case .weight(let weight): "\"\(weight.rawValue)\""
        case .sign(let sign): "\"\(sign.rawValue)\""
        case .number(let number): if case .number(_, whole: true) = part.kind { figure(number) } else { String(number) }
        case .numbers(let numbers): "[" + numbers.map { String($0) }.joined(separator: ", ") + "]"
        case .pair(let pair): String(format: "{ \"light\": \"#%06X\", \"dark\": \"#%06X\" }", pair.light, pair.dark)
        case .none: "\"none\""
        }
    }
    /// The text of a file with other colours for some of the four, and all else as the person wrote it.
    static func putting(_ inks: ChatInks, where was: ChatInks, in text: String) throws(ThemeJSON.Mistake) -> String {
        var text = text
        for part in ChatInks.Part.allCases where inks[part] != was[part] {
            text = try ThemeJSON(text).putting(Self.text(.pair(inks[part]), part.named), group: "colours", aliases: aliases["colours"] ?? [], key: part.named.name)
        }
        return text
    }
    static func naming(_ name: String, in text: String) throws(ThemeJSON.Mistake) -> String { try ThemeJSON(text).putting(ThemeJSON.quoted(name), group: nil, key: "name") }

    /// For editors, which complete the names by it and mark what isn't one: docs/theme.schema.json.
    static var schemaText: String {
        func words(_ all: [String]) -> OrderedJSON { .array(all.map(OrderedJSON.string)) }
        func object(_ members: [(String, OrderedJSON)]) -> OrderedJSON { .object(members.map { OrderedJSON.Member($0.0, $0.1) }) }
        func number(_ range: ClosedRange<Double>, whole: Bool = false) -> [(String, OrderedJSON)] {
            [("type", .string(whole ? "integer" : "number")), ("minimum", .literal(figure(range.lowerBound))), ("maximum", .literal(figure(range.upperBound)))]
        }
        func rule(_ part: ChatThemePart) -> OrderedJSON {
            let own: [(String, OrderedJSON)] = switch part.kind {
            case .font: [("type", .string("string")), ("examples", words(ChatFace.own.map(\.name)))]
            case .weight: [("enum", words(ChatWeight.allCases.map(\.rawValue)))]
            case .sign: [("enum", words(ChatSignKind.allCases.map(\.rawValue)))]
            case .number(let range, let whole): number(range, whole: whole)
            case .numbers(let range, let most): [("type", .string("array")), ("minItems", .literal("1")), ("maxItems", .literal(String(most))), ("items", object(number(range)))]
            case .colour(let none): [("$ref", .string(none ? "#/definitions/colourOrNone" : "#/definitions/colour"))]
            }
            return object([("description", .string(part.says + "."))] + own)
        }
        let hex = object([("type", .string("string")), ("pattern", .string("^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$"))])
        let pair = object([("type", .string("object")), ("properties", object([("light", hex), ("dark", hex)])), ("additionalProperties", .literal("false")), ("minProperties", .literal("1"))])
        var properties: [(String, OrderedJSON)] = [
            ("$schema", object([("type", .string("string"))])),
            ("version", object([("description", .string("The version of this format.")), ("const", .literal(String(version)))])),
            ("name", object([("description", .string("What Settings calls the theme.")), ("type", .string("string")), ("minLength", .literal("1")), ("maxLength", .literal("60"))])),
            ("base", object([("description", .string("The ready style it stands on. Only what is otherwise than there has to be in the file.")), ("enum", words(bases.map(\.rawValue)))])),
        ]
        for group in ChatThemePart.groups {
            properties.append((group, object([("type", .string("object")), ("additionalProperties", .literal("false")),
                                              ("properties", object(ChatThemePart.allCases.filter { $0.group == group }.map { ($0.name, rule($0)) }))])))
            if group == "spacing" { properties.append((ChatThemePart.headingSign.rawValue, rule(.headingSign))) }
        }
        let whole = object([
            ("$schema", .string("http://json-schema.org/draft-07/schema#")), ("title", .string("A theme for the chats of Shellstar")), ("type", .string("object")),
            ("additionalProperties", .literal("false")), ("properties", object(properties)),
            ("definitions", object([("colour", object([("anyOf", .array([hex, pair, object([("enum", words(["auto"]))])]))])),
                                    ("colourOrNone", object([("anyOf", .array([hex, pair, object([("enum", words(["auto", "none"]))])]))]))])),
        ])
        return lines(whole, "") + "\n"
    }
    /// JSON with a line for each member, and what has none in it in one.
    private static func lines(_ value: OrderedJSON, _ margin: String) -> String {
        guard case .object(let members) = value, members.contains(where: { if case .object = $0.value { true } else { false } }) else {
            if case .object(let members) = value { return "{ " + members.map { "\(ThemeJSON.quoted($0.key)): \($0.value.text)" }.joined(separator: ", ") + " }" }
            return value.text
        }
        return "{\n" + members.map { "\(margin)  \(ThemeJSON.quoted($0.key)): " + lines($0.value, margin + "  ") }.joined(separator: ",\n") + "\n\(margin)}"
    }
}
