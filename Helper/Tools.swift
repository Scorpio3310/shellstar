import Foundation

/// What is wrong with the arguments of a call, before anything is sent to the app.
enum ArgumentProblem: Error, Equatable, Sendable {
    case unknown(String)
    case missing(String)
    case wrongType(String)
}

extension BrowserTool {
    /// A tool by its MCP name (`browser_click`) or its command (`click`).
    static func named(_ name: String) -> BrowserTool? {
        all.first { $0.command.toolName == name || $0.command.rawValue == name }
    }

    func parameter(_ name: String) -> Parameter? {
        parameters.first { $0.name == name }
    }

    // MARK: The short list

    /// The same tool with other words and fewer parameters listed. It takes the ones that are left out all the same.
    private func short(_ summary: String? = nil, _ names: [String], _ words: [String: String] = [:]) -> BrowserTool {
        let listed = names.compactMap { name in
            parameter(name).map { Parameter(name: $0.name, type: $0.type, required: $0.required, summary: words[name] ?? $0.summary, standard: nil, minimum: nil) }
        }
        return BrowserTool(command: command, summary: summary ?? self.summary, parameters: listed, positional: positional)
    }
    /// The tools most tasks need, at about half the tokens, for `--mcp --tools short`: to be compared with the whole
    /// list on real small models before any chat gets it. What it does not list goes on working for who calls it.
    static func brief(without: Set<String>) -> [BrowserTool] {
        let sees = !without.contains(BrowserCommand.screenshot.rawValue)
        let list: [(BrowserCommand, String?, [String], [String: String])] = [
            (.open, nil, ["url"], [:]),
            (.reload, "Load the page again, as after a change to the code.", [], [:]),
            (.snapshot, "List the whole page again: its controls, each with a ref.", ["scope", "all", "tab"], ["scope": "ref of a part"]),
            (.find, "Find elements by their text, name or label. One in a table comes with its row's controls.", ["text"], ["text": "what to look for"]),
            (.click, sees ? nil : "Click an element.", ["ref"] + (sees ? ["x", "y"] : []) + ["how", "wait_for", "dialog"],
             ["dialog": "answer to a page dialog you were told of: accept, or a prompt's text"]),
            (.fill, nil, ["fields", "ref", "text"], [:]),
            (.press, nil, ["key", "wait_for"], [:]),
            (.wait, "Wait until the page shows a text.", ["text", "timeout"], ["timeout": "seconds, 10 unless given"]),
            (.text, "The page's readable text, or the parts that have some words.", ["find", "scope", "tab"], ["scope": "ref of a part"]),
            (.console, "New console messages, page errors and failed requests.", ["tab"], [:]),
            (.network, "The page's requests: status, URL, time, and why one failed.", ["failed", "tab"], [:]),
            (.screenshot, nil, ["all", "tab"], [:]),
            (.resize, "Lay the page out at another size, and say whether it fits.", ["device", "width", "height"], ["device": "phone, tablet, laptop, desktop, or fit for the pane's own size"]),
            (.tabs, "List the browser's tabs, or open, select or close one.", ["action", "tab", "url"], ["tab": "such as t2", "url": "for new"]),
            (.eval, nil, ["expression"], [:]),
        ]
        return list.compactMap { command, summary, names, words in
            guard !without.contains(command.rawValue), let tool = all.first(where: { $0.command == command }) else { return nil }
            return tool.short(summary, names, words)
        }
    }

    // MARK: What other browser tools call the same things

    /// A name without its case, blanks and marks: `take_screenshot`, `takeScreenshot`.
    private static func plain(_ name: String) -> String { String(name.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// The tool another browser server has under this name, such as `browser_navigate`. Only names that mean the same.
    static func near(_ name: String) -> BrowserTool? {
        var name = name
        for prefix in ["mcp__shellstar-browser__", "mcp__shellstar_browser__", "shellstar-browser_", "shellstar_browser_"] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
        }
        if let tool = named(name) { return tool }
        if name.hasPrefix(BrowserWire.toolPrefix) { name.removeFirst(BrowserWire.toolPrefix.count) }
        let command: BrowserCommand? = switch plain(name) {
        case "navigate", "navigatepage", "navigateto", "goto", "gotourl", "visit", "openurl", "openpage": .open
        case "navigateback", "goback": .back
        case "navigateforward", "goforward": .forward
        case "refresh", "reloadpage": .reload
        case "takesnapshot", "getsnapshot": .snapshot
        case "typetext": .type
        case "fillform", "fillfield": .fill
        case "presskey", "keypress": .press
        case "selectoption": .select
        case "waitfor", "waitfortext": .wait
        case "gettext", "readtext", "readpage", "getpagetext": .text
        case "consolemessages", "listconsolemessages", "readconsole", "getconsole": .console
        case "networkrequests", "listnetworkrequests", "requests": .network
        case "takescreenshot": .screenshot
        case "evaluate", "evaluatescript", "javascript", "runjavascript": .eval
        case "resizepage", "setviewport": .resize
        case _ where manner(name) != nil: .click
        case "listtabs", "tab": .tabs
        default: BrowserCommand.allCases.first { plain($0.rawValue) == plain(name) }
        }
        return command.flatMap { command in all.first { $0.command == command } }
    }

    /// How a click is done, by the name another browser server has for a tool of its own, such as `browser_hover`.
    static func manner(_ name: String) -> BrowserClick? {
        var name = name
        if let last = name.range(of: BrowserWire.toolPrefix, options: .backwards) { name = String(name[last.upperBound...]) }
        return switch plain(name) {
        case "hover", "hoverelement", "mousehover", "hoverover": .hover
        case "doubleclick", "dblclick": .double
        case "rightclick", "contextclick": .right
        default: nil
        }
    }
    /// What other browser tools say of a click in arguments of their own: `button: right`, `clickCount: 2`, `doubleClick: true`.
    private func manner(_ key: String, _ value: JSONValue) -> BrowserClick? {
        guard command == .click else { return nil }
        return switch (Self.plain(key), value) {
        case ("button", .string("right")): .right
        case ("clickcount", .integer(2)), ("doubleclick", .bool(true)), ("double", .bool(true)): .double
        case ("hover", .bool(true)): .hover
        default: nil
        }
    }

    /// The parameter meant by a name this tool does not have: its own in another spelling, `waitFor`, or the one other
    /// browser tools have for it, `target` for `ref`. Nil when the name could mean anything else.
    func meant(_ key: String) -> Parameter? {
        let plain = Self.plain(key)
        if let own = parameters.first(where: { Self.plain($0.name) == plain }) { return own }
        let elements: Set<String> = ["target", "uid", "elementref", "elementid", "selector", "locator", "element"]
        let name: String? = switch (command, plain) {
        case (.snapshot, "ref"), (.text, "ref"): "scope"
        case (.snapshot, _) where elements.contains(plain), (.text, _) where elements.contains(plain): "scope"
        case (_, _) where elements.contains(plain) && parameter("ref") != nil: "ref"
        case (.open, "address"), (.open, "link"), (.open, "href"), (.open, "uri"), (.tabs, "address"): "url"
        case (.click, "text"), (.click, "name"), (.click, "label"): "ref"
        case (.fill, "value"), (.fill, "content"), (.type, "value"), (.type, "content"): "text"
        case (.select, "text"), (.select, "option"), (.select, "label"), (.select, "values"): "value"
        case (.press, "keys"): "key"
        case (.find, "query"), (.find, "search"), (.find, "label"), (.find, "placeholder"): "text"
        case (.wait, "time"), (.wait, "seconds"), (.wait, "duration"): "timeout"
        case (.wait, "waitfor"): "text"
        case (.click, "waitfortext"), (.press, "waitfortext"): "wait_for"
        case (.text, "limit"), (.text, "maxchars"), (.text, "maxcharacters"): "amount"
        case (.screenshot, "fullpage"), (.screenshot, "full"): "all"
        case (.network, "filter"): "url"
        case (.scroll, "until"), (.scroll, "text"), (.scroll, "untiltext"), (.scroll, "goal"): "to"
        case (.eval, "script"), (.eval, "code"), (.eval, "function"), (.eval, "javascript"), (.eval, "js"): "expression"
        case (.tabs, "tabid"): "tab"
        case (_, "tabid"): "tab"
        default: nil
        }
        return name.flatMap(parameter)
    }

    /// An argument that changes nothing: words about the call, or one that asks for what the tool does anyway.
    func idle(_ key: String, _ value: JSONValue) -> Bool {
        switch (Self.plain(key), value) {
        case ("description", _), ("reason", _), ("explanation", _), ("thought", _), ("intent", _): true
        case ("button", .string("left")), ("clickcount", .integer(1)), ("doubleclick", .bool(false)), ("modifiers", .array([])): command == .click
        case ("submit", .bool(false)), ("slowly", _): command == .type || command == .fill
        case ("interactive", .bool(true)), ("compact", _): command == .snapshot
        case ("type", _), ("format", _), ("scale", _): command == .screenshot
        case ("timeout", _): parameter("timeout") == nil
        default: false
        }
    }

    /// Tools that only look. Clients may run them without asking and side by side.
    var readOnly: Bool {
        switch command {
        case .status, .snapshot, .find, .wait, .text, .console, .network, .screenshot: true
        default: false
        }
    }

    /// Tools that remove what cannot be brought back. Clients that weigh hints may ask first.
    var destructive: Bool { command == .clearData }

    /// The JSON Schema of the tool's arguments, its parameters in the table's order. A default and a minimum say
    /// what leaving a parameter out means, so that a small model is not drawn into filling it in.
    var inputSchema: JSONValue {
        let properties = listed.map { parameter in
            var fields: [JSONValue.Member] = [.init(key: "type", value: .string(parameter.type)),
                                              .init(key: "description", value: .string(parameter.summary))]
            // Its names are the page's, so the schema can't list them.
            if parameter.type == "object" { fields.append(.init(key: "additionalProperties", value: .bool(true))) }
            if let standard = parameter.standard, let value = JSONValue.parse(Data(standard.utf8)) {
                fields.append(.init(key: "default", value: value))
            }
            if let minimum = parameter.minimum { fields.append(.init(key: "minimum", value: .integer(Int64(minimum)))) }
            return JSONValue.Member(key: parameter.name, value: .object(fields))
        }
        var schema: [JSONValue.Member] = [.init(key: "type", value: "object"), .init(key: "properties", value: .object(properties))]
        let required = listed.filter(\.required).map { JSONValue.string($0.name) }
        // JSON Schema's older drafts take no empty list here.
        if !required.isEmpty { schema.append(.init(key: "required", value: .array(required))) }
        return .object(schema)
    }

    /// The request's arguments from loosely typed values: a model may send `"5"` for 5 or `"true"` for true,
    /// and the command line has nothing but words. A null counts as not given.
    func arguments(_ values: [JSONValue.Member]) throws(ArgumentProblem) -> BrowserArguments { try read(values).arguments }

    /// The arguments, and a line for each that was not given as this tool has it: how it was taken. Nothing is guessed
    /// that could mean two things, and nothing is left out without a word.
    func read(_ values: [JSONValue.Member]) throws(ArgumentProblem) -> (arguments: BrowserArguments, said: [String]) {
        var fields: [JSONValue.Member] = [], said: [String] = []
        let given = Set(values.filter { $0.value != .null }.map(\.key))
        // The tool's own names first: another name for one of them never takes its place.
        for member in values.sorted(by: { (parameter($0.key) == nil ? 1 : 0, $0.key) < (parameter($1.key) == nil ? 1 : 0, $1.key) }) {
            if case .null = member.value { continue }
            var key = member.key
            if parameter(key) == nil, let how = manner(key, member.value), !given.contains("how"), !fields.contains(where: { $0.key == "how" }) {
                fields.append(.init(key: "how", value: .string(how.rawValue)))
                said.append("Took \(key) as how: \(how.rawValue).")
                continue
            }
            if parameter(key) == nil {
                if let meant = meant(key), !given.contains(meant.name), !fields.contains(where: { $0.key == meant.name }) {
                    key = meant.name
                    if Self.plain(key) != Self.plain(member.key) { said.append("Took \(member.key) as \(key).") }
                } else if idle(key, member.value) || Self.plain(key) == "element" && given.contains("ref") && parameter("ref") != nil {
                    // Playwright's tools want the element in words beside its ref.
                    said.append("Ignored \(key): \(command.toolName) has no such argument.")
                    continue
                } else {
                    throw .unknown(member.key)
                }
            }
            guard let parameter = parameter(key) else { throw .unknown(member.key) }
            guard let typed = Self.coerce(member.value, to: parameter.type) else { throw .wrongType(key) }
            fields.removeAll { $0.key == key }
            fields.append(.init(key: key, value: typed))
        }
        // One field, or a form: the schema can't say that either will do.
        if command == .fill, !fields.contains(where: { $0.key == "fields" }) {
            for name in ["ref", "text"] where !fields.contains(where: { $0.key == name }) { throw .missing(name) }
        }
        for parameter in parameters where parameter.required && !fields.contains(where: { $0.key == parameter.name }) {
            throw .missing(parameter.name)
        }
        do {
            return (try JSONDecoder().decode(BrowserArguments.self, from: JSONValue.object(fields).serialized()), said)
        } catch {
            // Only a table that names a field BrowserArguments does not have, or gives it another type, gets here.
            throw .wrongType(fields.map(\.key).joined(separator: ", "))
        }
    }

    static func coerce(_ value: JSONValue, to type: String) -> JSONValue? {
        func whole(_ number: Double) -> Int64? {
            number.isFinite && number == number.rounded() && abs(number) < 1e15 ? Int64(number) : nil
        }
        // `"390px"`, `"2s"`, `"500 ms"`: the unit is the one the parameter has, or says which other it is.
        func measured(_ words: String) -> Double? {
            let words = words.trimmingCharacters(in: .whitespaces).lowercased()
            for (unit, factor) in [("ms", 0.001), ("px", 1), ("seconds", 1), ("second", 1), ("sec", 1), ("s", 1)] where words.hasSuffix(unit) {
                return Double(words.dropLast(unit.count).trimmingCharacters(in: .whitespaces)).map { $0 * factor }
            }
            return Double(words)
        }
        switch (type, value) {
        case ("string", .string): return value
        // One value in a list, as `values: ["Slovenia"]`.
        case ("string", .array(let list)) where list.count == 1: return coerce(list[0], to: type)
        case ("string", .integer(let number)): return .string(String(number))
        case ("string", .number(let number)): return .string(whole(number).map(String.init) ?? String(number))
        case ("string", .bool(let flag)): return .string(flag ? "true" : "false")
        case ("integer", .integer): return value
        case ("integer", .number(let number)): return whole(number).map(JSONValue.integer)
        case ("integer", .string(let words)):
            let trimmed = words.trimmingCharacters(in: .whitespaces)
            if let number = Int64(trimmed) { return .integer(number) }
            return measured(trimmed).flatMap(whole).map(JSONValue.integer)
        case ("number", .integer(let number)): return .number(Double(number))
        case ("number", .number): return value
        case ("number", .string(let words)):
            return measured(words).flatMap { $0.isFinite ? JSONValue.number($0) : nil }
        case ("boolean", .bool): return value
        case ("boolean", .string(let words)):
            switch words.trimmingCharacters(in: .whitespaces).lowercased() {
            case "true": return .bool(true)
            case "false": return .bool(false)
            default: return nil
            }
        case ("object", .object(let members)):
            // A form in another tool's shape: {"ref": "e3", "value": "Ada"} alone is one field.
            if let field = field(value) { return .array([field]) }
            return pairs(members.map { ($0.key, $0.value) })
        case ("object", .array(let list)):
            let fields = list.compactMap(field)
            return !fields.isEmpty && fields.count == list.count ? .array(fields) : nil
        // The object as text, as some models send it and as the command line has it.
        case ("object", .string(let words)):
            guard let parsed = JSONValue.parse(Data(words.utf8)) else { return nil }
            if case .string = parsed { return nil }
            return coerce(parsed, to: type)
        default: return nil
        }
    }
    /// Names with their values as the app takes them. Nil when a value is none, or there is nothing.
    private static func pairs(_ members: [(String, JSONValue)]) -> JSONValue? {
        var fields: [JSONValue] = []
        for (name, value) in members {
            if case .null = value { continue }
            // Several options of one list, a line for each.
            if case .array(let several) = value, several.count > 1 {
                let lines = several.compactMap { coerce($0, to: "string") }.compactMap { if case .string(let line) = $0 { line } else { nil } }
                guard lines.count == several.count else { return nil }
                fields.append(.object(["name": .string(name), "value": .string(lines.joined(separator: "\n"))]))
                continue
            }
            guard let text = coerce(value, to: "string") else { return nil }
            fields.append(.object(["name": .string(name), "value": text]))
        }
        return fields.isEmpty ? nil : .array(fields)
    }
    /// One field of a list, as Playwright's tools take them: its name or ref under one word, its value under another.
    private static func field(_ item: JSONValue) -> JSONValue? {
        guard case .object(let members) = item else { return nil }
        func first(_ keys: [String]) -> JSONValue? { keys.lazy.compactMap { key in members.first { $0.key == key && $0.value != .null }?.value }.first }
        guard let value = first(["value", "text", "checked"]), let name = first(["ref", "target", "name", "label", "field", "element"]),
              case .string(let called) = name else { return nil }
        return pairs([(called, value)]).flatMap { if case .array(let list) = $0 { list.first } else { nil } }
    }

    static func kind(_ type: String) -> String {
        switch type {
        case "integer": "a whole number"
        case "number": "a number"
        case "boolean": "true or false"
        case "object": "names with their values, such as {\"Email\": \"a@b.c\"}"
        default: "text"
        }
    }

    /// The problem in words for a model that called the MCP tool.
    func explain(_ problem: ArgumentProblem) -> String {
        let name = command.toolName
        switch problem {
        case .unknown(let key):
            if Self.plain(key) == "submit" { return "\(name) does not send a form. When it is filled, click its button, or press Enter with \(BrowserCommand.press.toolName)." }
            let known = listed.map(\.name).joined(separator: ", ")
            return known.isEmpty ? "\(name) takes no arguments, and \"\(key)\" is not one."
                : "\(name) has no argument \"\(key)\". It takes: \(known)."
        case .missing(let key):
            return "\(name) needs \"\(key)\"" + (parameter(key).map { ": \($0.summary)." } ?? ".")
        case .wrongType(let key):
            return "\"\(key)\" of \(name) must be " + (parameter(key).map { Self.kind($0.type) } ?? "something else") + "."
        }
    }

    /// `fill <ref> <text>`, `snapshot [scope] [--all] [--amount n]`: the command as the command line takes it.
    var usage: String {
        // Its second word is a page or a tab, by the first.
        if command == .tabs { return "tabs [list | new [<url>] | select <tab> | close [<tab>]]" }
        var words = [command.rawValue]
        for name in positional {
            words.append(parameter(name)?.required == true ? "<\(name)>" : "[\(name)]")
        }
        for parameter in parameters where !positional.contains(parameter.name) {
            words.append(parameter.type == "boolean" ? "[--\(parameter.name)]" : "[--\(parameter.name) \(Self.placeholder(parameter))]")
        }
        return words.joined(separator: " ")
    }

    static func placeholder(_ parameter: Parameter) -> String {
        parameter.type == "integer" || parameter.type == "number" ? "n" : parameter.type == "object" ? "<json>" : "<\(parameter.name)>"
    }
}
