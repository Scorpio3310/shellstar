import Foundation
import Synchronization

/// How long a reply of OpenCode's may get on oMLX. OpenCode keeps that much of the context window free, and sums the
/// conversation up once the rest is full. oMLX's launcher tells it oMLX's own figure for replies, 32,768 tokens unless it
/// was changed, which in oMLX is only what a request gets that names none. On a window of 40K that leaves the
/// conversation about 9,000 tokens, little more than OpenCode's own prompt and tools take. So the app names the limit that
/// its recipes give on every other engine, a quarter of the window (`Recipe.output`), in the configuration OpenCode gets
/// inline (`OPENCODE_CONFIG_CONTENT`), which goes over the file oMLX's launcher writes.
enum OpenCodeLimit {
    /// What oMLX says of a model: its context window, and the most tokens of a reply where a request names none.
    struct Window: Equatable, Sendable {
        var context: Int
        var output: Int?
    }
    /// The provider oMLX's launcher writes for OpenCode.
    static let provider = "omlx"
    /// The most OpenCode asks for by itself, whatever its configuration says.
    static let most = 32000

    /// oMLX's models as its list was read last, by their names and aliases.
    private static let models = Mutex<[String: Window]>([:])
    static func note(_ found: [String: Window]) { models.withLock { $0 = found } }
    static func window(of model: String) -> Window? { models.withLock { $0[model] } }

    /// The limit to name for a window. Nil where OpenCode has as little already, by oMLX's figure or its own cap: then
    /// nothing is said, and the chat starts as it always did.
    static func reply(_ window: Window) -> Int? {
        guard window.context > 0 else { return nil }
        let room = EngineRun.output(window.context)
        // Without a figure of its own oMLX's launcher names the whole window.
        let theirs = min(window.output.flatMap { $0 > 0 ? $0 : nil } ?? window.context, most)
        return room < theirs ? room : nil
    }

    /// OpenCode's inline configuration with the model's limit in it and the room for a reply (`reserve`), beside what is
    /// there. Nil where there is nothing to say: the person's own inline configuration or the project's file (`project`) has
    /// a limit for this model, or what is there does not read as a configuration. `files`: all of theirs, for the room.
    static func content(model: String, window: Window?, existing: String?, project: [String] = [], files: [OrderedJSON] = []) -> String? {
        guard let window, window.context > 0 else { return nil }
        let path = ["provider", provider, "models", model, "limit"]
        var config: [OrderedJSON.Member] = []
        if let existing, !existing.allSatisfy(\.isWhitespace) {
            guard case .object(let members)? = OpenCodeRules.parse(existing) else { return nil }
            config = members
        }
        guard value(at: path, in: config) == nil else { return nil }
        for text in project {
            if case .object(let members)? = OpenCodeRules.parse(text), value(at: path, in: members) != nil { return nil }
        }
        let before = config
        if let reply = reply(window) {
            let limit = OrderedJSON.object([.init("context", .literal(String(window.context))), .init("output", .literal(String(reply)))])
            guard let made = put(limit, at: path[...], in: config) else { return nil }
            config = made
        }
        reserve(EngineRun.output(window.context), in: &config, files: files)
        return config == before ? nil : OrderedJSON.object(config).text
    }

    /// How much of the window OpenCode 2 keeps free: it sums a conversation up by this (`compaction.reserved`), and not by
    /// the model's limit as version 1 does, for which it changes nothing. By itself it keeps 16,000 tokens or 15 %: of a
    /// window of 40K more than a third, and of one of 16K less than a reply may take. So it is told what a reply may take.
    /// The person's own, by either of its names, stays, inline or in a file of theirs.
    static func reserve(_ reply: Int, in config: inout [OrderedJSON.Member], files: [OrderedJSON]) {
        for file in [OrderedJSON.object(config)] + files {
            guard case .object(let members) = file, let known = members[member: "compaction"] else { continue }
            guard case .object(let compaction) = known, compaction[member: "reserved"] == nil, compaction[member: "buffer"] == nil else { return }
        }
        if let made = put(.literal(String(reply)), at: ["compaction", "reserved"], in: config) { config = made }
    }

    /// The project's own configuration files of OpenCode's, as text. One that is no file, or a large one, is passed over.
    static func project(_ folder: String) -> [String] {
        ["opencode.json", "opencode.jsonc", ".opencode/opencode.json", ".opencode/opencode.jsonc"].compactMap { name in
            let path = (folder as NSString).appendingPathComponent(name)
            guard let facts = try? fm.attributesOfItem(atPath: path), facts[.type] as? FileAttributeType == .typeRegular,
                  let size = facts[.size] as? Int, size <= 1 << 20 else { return nil }
            return try? String(contentsOfFile: path, encoding: .utf8)
        }
    }

    private static func value(at path: [String], in members: [OrderedJSON.Member]) -> OrderedJSON? {
        guard let key = path.first, let value = members[member: key] else { return nil }
        guard path.count > 1 else { return value }
        guard case .object(let inner) = value else { return nil }
        return self.value(at: Array(path.dropFirst()), in: inner)
    }
    /// The members with a value at a path of objects, made where they are missing. Nil where something else stands there.
    private static func put(_ value: OrderedJSON, at path: ArraySlice<String>, in members: [OrderedJSON.Member]) -> [OrderedJSON.Member]? {
        guard let key = path.first else { return nil }
        var members = members
        guard path.count > 1 else {
            members[member: key] = value
            return members
        }
        var inner: [OrderedJSON.Member] = []
        if let known = members[member: key] {
            guard case .object(let found) = known else { return nil }
            inner = found
        }
        guard let filled = put(value, at: path.dropFirst(), in: inner) else { return nil }
        members[member: key] = .object(filled)
        return members
    }
}
