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
    func arguments(_ values: [JSONValue.Member]) throws(ArgumentProblem) -> BrowserArguments {
        var fields: [JSONValue.Member] = []
        for member in values.sorted(by: { $0.key < $1.key }) {
            if case .null = member.value { continue }
            guard let parameter = parameter(member.key) else { throw .unknown(member.key) }
            guard let typed = Self.coerce(member.value, to: parameter.type) else { throw .wrongType(member.key) }
            fields.removeAll { $0.key == member.key }
            fields.append(.init(key: member.key, value: typed))
        }
        for parameter in parameters where parameter.required && !fields.contains(where: { $0.key == parameter.name }) {
            throw .missing(parameter.name)
        }
        do {
            return try JSONDecoder().decode(BrowserArguments.self, from: JSONValue.object(fields).serialized())
        } catch {
            // Only a table that names a field BrowserArguments does not have, or gives it another type, gets here.
            throw .wrongType(fields.map(\.key).joined(separator: ", "))
        }
    }

    static func coerce(_ value: JSONValue, to type: String) -> JSONValue? {
        func whole(_ number: Double) -> Int64? {
            number.isFinite && number == number.rounded() && abs(number) < 1e15 ? Int64(number) : nil
        }
        switch (type, value) {
        case ("string", .string): return value
        case ("string", .integer(let number)): return .string(String(number))
        case ("string", .number(let number)): return .string(whole(number).map(String.init) ?? String(number))
        case ("string", .bool(let flag)): return .string(flag ? "true" : "false")
        case ("integer", .integer): return value
        case ("integer", .number(let number)): return whole(number).map(JSONValue.integer)
        case ("integer", .string(let words)):
            let trimmed = words.trimmingCharacters(in: .whitespaces)
            if let number = Int64(trimmed) { return .integer(number) }
            return Double(trimmed).flatMap(whole).map(JSONValue.integer)
        case ("number", .integer(let number)): return .number(Double(number))
        case ("number", .number): return value
        case ("number", .string(let words)):
            return Double(words.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? JSONValue.number($0) : nil }
        case ("boolean", .bool): return value
        case ("boolean", .string(let words)):
            switch words.trimmingCharacters(in: .whitespaces).lowercased() {
            case "true": return .bool(true)
            case "false": return .bool(false)
            default: return nil
            }
        default: return nil
        }
    }

    static func kind(_ type: String) -> String {
        switch type {
        case "integer": "a whole number"
        case "number": "a number"
        case "boolean": "true or false"
        default: "text"
        }
    }

    /// The problem in words for a model that called the MCP tool.
    func explain(_ problem: ArgumentProblem) -> String {
        let name = command.toolName
        switch problem {
        case .unknown(let key):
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
        parameter.type == "integer" || parameter.type == "number" ? "n" : "<\(parameter.name)>"
    }
}
