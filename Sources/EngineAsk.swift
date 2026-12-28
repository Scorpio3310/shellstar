import Foundation

/// What a request to the engine asks for, read of its bytes, which stay as they are: an engine finds what it has read of a conversation
/// before by its words, and one that is written anew is read again from its beginning. Only what goes beyond the model is cut out.
///
/// It goes by what is known, not by what is feared: of a request's members, tools and pictures those stay that the app knows to be the
/// model's own work. A tool that the engine would run itself, as a search of the web, is taken out and the model told so; a picture that
/// it would fetch from an address is left out where it stood. What can't be read here is refused, as the engine might read it otherwise.
struct EngineAsk {
    enum Verdict: Equatable {
        /// To the engine, as it came or without what was cut out.
        case pass([UInt8]?)
        case refuse(Int, String)
    }
    var verdict: Verdict
    var model: String?
    /// What was cut out, by its name.
    var cut: [String] = []

    /// The members of a request that are the model's: what it reads, how it writes, and the tools that whoever asks runs itself. For all of
    /// the ways to ask, as an engine passes over the ones it doesn't know.
    static let members: Set<String> = Set("""
        model messages system input instructions prompt suffix stream stream_options max_tokens max_completion_tokens max_output_tokens
        max_tool_calls temperature top_p top_k min_p top_a typical_p tfs_z n best_of echo stop stop_sequences stop_token_ids seed user
        presence_penalty frequency_penalty repetition_penalty repeat_penalty repetition_context_size repeat_last_n logit_bias logprobs top_logprobs
        xtc_probability xtc_threshold dry_multiplier dry_base dry_allowed_length dry_penalty_last_n dynatemp_range dynatemp_exponent
        mirostat mirostat_tau mirostat_eta samplers ignore_eos n_predict num_predict num_ctx n_keep
        tools tool_choice parallel_tool_calls functions function_call response_format json_schema grammar guided_json guided_grammar format
        reasoning reasoning_effort reasoning_format reasoning_budget thinking thinking_budget thinking_budget_tokens enable_thinking think
        preserve_thinking chat_template_kwargs chat_template_args text verbosity output_config output_format context_management betas
        metadata client_metadata include store previous_response_id truncation background safety_identifier service_tier speed
        prompt_cache_key prompt_cache_retention cache_control cache_prompt id_slot slot_id keep_alive ttl options prediction modalities
        timings_per_token return_progress name verbose
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// - Parameters:
    ///   - path: the engine's address that is asked.
    ///   - why: what holds the chat. With the internet open, but for some sites or the local network, the engine may search the web for it.
    ///   - away: why a model can't be asked: it runs elsewhere. Nil for one on this Mac.
    static func judge(_ body: [UInt8], path: String, why: LocalServices.Why, away: (String) -> String? = { _ in nil }) -> EngineAsk {
        let online = why == .sites || why == .network
        return body.withUnsafeBufferPointer { bytes in
            var reader = JSONBytes(bytes)
            guard let members = reader.whole(), let said = JSONBytes.named(members) else { return EngineAsk(verdict: .refuse(400, unread)) }
            var ask = EngineAsk(verdict: .pass(nil))
            ask.model = said["model"].flatMap { reader.text($0) }
            guard said["model"] == nil || ask.model != nil else { ask.verdict = .refuse(400, unread); return ask }
            if let model = ask.model, let why = away(model) { ask.verdict = .refuse(403, why); return ask }
            // Ollama's own addresses take the model by an older member too.
            let older = path.hasPrefix("/api/")
            if older, let range = said["name"] {
                guard let name = reader.text(range) else { ask.verdict = .refuse(400, unread); return ask }
                if !name.isEmpty, let why = away(name) { ask.verdict = .refuse(403, why); return ask }
            }
            // Of each member what goes on: nil as it is, or other words in its place.
            var other: [String: [UInt8]] = [:], left: [String] = []
            for name in ["messages", "input", "system", "instructions", "prompt"] {
                guard let range = said[name], let first = reader.first(range), first == UInt8(ascii: "[") || first == UInt8(ascii: "{") else { continue }
                // Tools can stand among the messages too, as Codex adds some on the way.
                var more: [String] = [], pointed = false
                let edits = reader.pictures(range) { inner in
                    guard let some = tools(inner, reader, path: path, online: online) else { return nil }
                    more += some.left
                    pointed = pointed || some.pointed
                    return (range: inner, words: some.made ?? [])
                }
                guard let edits else { ask.verdict = .refuse(400, unread); return ask }
                if edits.isEmpty { continue }
                other[name] = reader.with(edits, in: range)
                if edits.contains(where: { reader.first($0.range) != UInt8(ascii: "[") }) { ask.cut.append("a picture by its address") }
                if pointed { ask.cut.append(Self.pointed) }
                left += more
                ask.cut += more
            }
            if let range = said["tools"], reader.first(range) == UInt8(ascii: "[") {
                guard let some = tools(range, reader, path: path, online: online) else { ask.verdict = .refuse(400, unread); return ask }
                ask.cut += some.left
                // A request for nothing else, as Claude Code makes one for each search: whoever asked hears it.
                guard some.left.isEmpty || some.kept > 0 else { ask.verdict = .refuse(400, words(some.left, why)); return ask }
                left += some.left
                other["tools"] = some.made
                if some.pointed { ask.cut.append(Self.pointed) }
            }
            var gone = Set(members.map { $0.name }.filter { !Self.members.contains($0) || $0 == "name" && !older })
            ask.cut += gone.sorted()
            // The form that an answer is to have, and whatever else has a schema in it.
            for member in members where !gone.contains(member.name) && !["model", "tools", "messages", "input", "system", "instructions", "prompt"].contains(member.name) {
                guard let edits = reader.schemas(member.value, named: member.name) else { ask.verdict = .refuse(400, unread); return ask }
                if edits.isEmpty { continue }
                other[member.name] = reader.with(edits, in: member.value)
                ask.cut.append(Self.pointed)
            }
            if let range = said["tool_choice"], reader.first(range) == UInt8(ascii: "{"), let choice = reader.object(range),
               !["function", "tool", "auto", "any", "none", "custom", "allowed_tools"].contains(choice["type"].flatMap { reader.text($0) } ?? "function") {
                gone.insert("tool_choice")
            }
            if !left.isEmpty { tell(words(left, why), path, said, reader, &other) }
            guard !gone.isEmpty || !other.isEmpty else { return ask }
            var made: [UInt8] = [UInt8(ascii: "{")]
            made.reserveCapacity(bytes.count + 1024)
            func add(_ name: [UInt8], _ value: [UInt8]) {
                if made.count > 1 { made.append(UInt8(ascii: ",")) }
                made += name + [UInt8(ascii: ":")] + value
            }
            for member in members where !gone.contains(member.name) {
                add(Array(bytes[member.key]), other.removeValue(forKey: member.name) ?? Array(bytes[member.value]))
            }
            // What the model is told, where the request had no such member.
            for (name, value) in other.sorted(by: { $0.key < $1.key }) { add(quoted(name), value) }
            made.append(UInt8(ascii: "}"))
            ask.verdict = .pass(made)
            return ask
        }
    }
    private static let pointed = "a schema by its address"
    /// A list of tools without those that the engine would run, and without what their schemas have elsewhere. `made`: nil where it stays as it
    /// is. Nil when it can't be read.
    private static func tools(_ range: Range<Int>, _ reader: JSONBytes, path: String, online: Bool) -> (made: [UInt8]?, left: [String], kept: Int, pointed: Bool)? {
        guard let tools = reader.elements(range) else { return nil }
        var kept: [[UInt8]] = [], left: [String] = [], pointed = false
        for tool in tools {
            if let name = foreign(tool, reader, path: path, online: online) { left.append(name); continue }
            guard let edits = reader.schemas(tool, named: "tool") else { return nil }
            pointed = pointed || !edits.isEmpty
            kept.append(reader.with(edits, in: tool))
        }
        guard !left.isEmpty || pointed else { return (nil, [], kept.count, false) }
        return ([UInt8(ascii: "[")] + Array(kept.joined(separator: [UInt8(ascii: ",")])) + [UInt8(ascii: "]")], left, kept.count, pointed)
    }
    static let unread = "\(appName) could not read this request to the model, so it was not sent."

    /// What the model, or who asked, is told of the tools that were taken out.
    static func words(_ tools: [String], _ why: LocalServices.Why) -> String {
        let search = tools.allSatisfy { $0.contains("search") }
        let what = search ? "Web search is off in this chat" : "Not available in this chat: " + Array(Set(tools)).sorted().joined(separator: ", ")
        let reason = switch why {
        case .internet: ": the person switched on Block Internet in \(appName), which keeps the chat to this Mac. Only they can change that, on the chat's Network page."
        case .folder: ": the person keeps this chat to its folder in \(appName), which closes the internet to it. Only they can change that."
        case .sites: ". The model's server would run it, past the sites that the person blocked in \(appName)."
        case .network: ". The model's server would run it, outside the sandbox that \(appName) keeps this chat in."
        }
        return what + reason + " Don't look for another way."
    }

    /// The name of a tool that the engine would run itself. Nil for one that whoever asks runs.
    private static func foreign(_ range: Range<Int>, _ reader: JSONBytes, path: String, online: Bool) -> String? {
        guard let tool = reader.object(range) else { return "a tool that can't be read" }
        func plain(_ word: String) -> String { String(word.unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || "_-.".unicodeScalars.contains($0)) }.prefix(60)) }
        guard let written = tool["type"] else { return tool["name"] != nil || tool["function"] != nil ? nil : "a tool without a kind" }
        guard let kind = reader.text(written) else { return "a tool without a kind" }
        if online, kind.hasPrefix("web_search") { return nil }
        switch path {
        case "/v1/messages", "/v1/messages/count_tokens":
            // Anthropic's own tools that run where the harness is, and the search among the tools themselves.
            return kind == "custom" || kind == "function" || ["bash_", "text_editor_", "computer_", "memory_", "tool_search_tool_"].contains { kind.hasPrefix($0) } ? nil : plain(kind)
        default:
            // A group of the harness's own, as Codex sends the tools of an MCP server.
            if kind == "namespace" {
                guard let inner = tool["tools"].flatMap({ reader.elements($0) }) else { return plain(kind) }
                return inner.lazy.compactMap { foreign($0, reader, path: path, online: online) }.first
            }
            if kind == "tool_search" { return tool["execution"].flatMap { reader.text($0) } == "client" ? nil : plain(kind) }
            return ["function", "custom", "local_shell", "apply_patch"].contains(kind) ? nil : plain(kind)
        }
    }

    /// Puts words at the end of what the model is told first, by the request's way of saying that.
    private static func tell(_ words: String, _ path: String, _ said: [String: Range<Int>], _ reader: JSONBytes, _ other: inout [String: [UInt8]]) {
        /// A string or a list of parts, with the words after it. Nil for anything else.
        func longer(_ value: Range<Int>, _ kind: String) -> [UInt8]? {
            let bytes = Array(reader.bytes[value])
            switch bytes.first {
            case UInt8(ascii: "\"")?: return Array(bytes.dropLast()) + quoted("\n\n" + words).dropFirst()
            case UInt8(ascii: "[")?:
                let part = Array("{\"type\":\"\(kind)\",\"text\":".utf8) + quoted(words) + [UInt8(ascii: "}")]
                return Array(bytes.dropLast()) + ((reader.elements(value)?.isEmpty ?? true) ? [] : [UInt8(ascii: ",")]) + part + [UInt8(ascii: "]")]
            default: return nil
            }
        }
        switch path {
        case "/v1/messages", "/v1/messages/count_tokens":
            other["system"] = said["system"].flatMap { longer($0, "text") } ?? quoted(words)
        case "/v1/responses":
            other["instructions"] = said["instructions"].flatMap { longer($0, "input_text") } ?? quoted(words)
        default:
            // Of the messages as they go on: a picture may have been left out of them.
            guard let range = said["messages"] else { return }
            let messages = other["messages"] ?? Array(reader.bytes[range])
            other["messages"] = messages.withUnsafeBufferPointer { now in
                let inner = JSONBytes(now), whole = 0 ..< now.count
                guard let list = inner.elements(whole) else { return messages }
                if let first = list.first, let message = inner.object(first), let role = message["role"].flatMap({ inner.text($0) }), ["system", "developer"].contains(role),
                   let content = message["content"], now[content.lowerBound] == UInt8(ascii: "\"") || now[content.lowerBound] == UInt8(ascii: "[") {
                    // The first message is a small part: written again whole, with its other members as they were.
                    let part = Array("{\"type\":\"text\",\"text\":".utf8) + quoted(words) + [UInt8(ascii: "}")]
                    let old = Array(now[content]), more = now[content.lowerBound] == UInt8(ascii: "\"")
                        ? Array(old.dropLast()) + quoted("\n\n" + words).dropFirst()
                        : Array(old.dropLast()) + ((inner.elements(content)?.isEmpty ?? true) ? [] : [UInt8(ascii: ",")]) + part + [UInt8(ascii: "]")]
                    return Array(now[..<content.lowerBound]) + more + Array(now[content.upperBound...])
                }
                let message = Array("{\"role\":\"system\",\"content\":".utf8) + quoted(words) + [UInt8(ascii: "}")]
                return [UInt8(ascii: "[")] + message + (list.isEmpty ? [] : [UInt8(ascii: ",")]) + Array(now[(whole.lowerBound + 1)...])
            }
        }
    }
    static func quoted(_ text: String) -> [UInt8] { Array((try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("\"\"".utf8)) }
}

/// JSON read where it lies, by the ranges of its parts, as strictly as the engines read it: what is not JSON to the letter has no parts here.
struct JSONBytes {
    typealias Member = (name: String, key: Range<Int>, value: Range<Int>)
    let bytes: UnsafeBufferPointer<UInt8>
    private var at = 0
    /// Deeper than any request goes.
    private static let deepest = 200

    init(_ bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    // MARK: Parts

    /// The members of the one object that all of the bytes are.
    mutating func whole() -> [Member]? {
        at = 0
        blank()
        guard at < bytes.count, bytes[at] == UInt8(ascii: "{"), let members = self.members(0) else { return nil }
        blank()
        return at == bytes.count ? members : nil
    }
    /// An object's members by name. Nil when one is there twice, or beside another that differs in no more than its case: readers of JSON
    /// don't agree on which of them counts.
    static func named(_ members: [Member]) -> [String: Range<Int>]? {
        var named: [String: Range<Int>] = [:], seen: Set<String> = []
        for member in members {
            guard seen.insert(member.name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()).inserted else { return nil }
            named[member.name] = member.value
        }
        return named
    }
    func object(_ range: Range<Int>) -> [String: Range<Int>]? {
        guard first(range) == UInt8(ascii: "{") else { return nil }
        var reader = self
        reader.at = range.lowerBound
        return reader.members(0).flatMap(Self.named)
    }
    func elements(_ range: Range<Int>) -> [Range<Int>]? {
        guard first(range) == UInt8(ascii: "[") else { return nil }
        var reader = self
        reader.at = range.lowerBound
        return reader.elements(0)
    }
    func first(_ range: Range<Int>) -> UInt8? { range.isEmpty ? nil : bytes[range.lowerBound] }
    /// A string's text. Nil for anything else.
    func text(_ range: Range<Int>) -> String? {
        guard first(range) == UInt8(ascii: "\""), range.count >= 2 else { return nil }
        let inside = bytes[(range.lowerBound + 1) ..< (range.upperBound - 1)]
        if !inside.contains(UInt8(ascii: "\\")) { return String(validating: inside, as: UTF8.self) }
        return (try? JSONSerialization.jsonObject(with: Data(bytes[range]), options: .fragmentsAllowed)) as? String
    }

    private mutating func members(_ depth: Int) -> [Member]? {
        guard depth < Self.deepest else { return nil }
        var found: [Member] = []
        at += 1
        blank()
        if at < bytes.count, bytes[at] == UInt8(ascii: "}") { at += 1; return found }
        while true {
            blank()
            let start = at
            guard string() else { return nil }
            let key = start ..< at
            blank()
            guard at < bytes.count, bytes[at] == UInt8(ascii: ":") else { return nil }
            at += 1
            blank()
            let from = at
            guard skip(depth + 1), let name = text(key) else { return nil }
            found.append((name, key, from ..< at))
            guard let more = next(UInt8(ascii: "}")) else { return nil }
            if !more { return found }
        }
    }
    private mutating func elements(_ depth: Int) -> [Range<Int>]? {
        guard depth < Self.deepest else { return nil }
        var found: [Range<Int>] = []
        at += 1
        blank()
        if at < bytes.count, bytes[at] == UInt8(ascii: "]") { at += 1; return found }
        while true {
            blank()
            let from = at
            guard skip(depth + 1) else { return nil }
            found.append(from ..< at)
            guard let more = next(UInt8(ascii: "]")) else { return nil }
            if !more { return found }
        }
    }
    /// Past a comma, or past the end. Nil for anything else.
    private mutating func next(_ end: UInt8) -> Bool? {
        blank()
        guard at < bytes.count, bytes[at] == end || bytes[at] == UInt8(ascii: ",") else { return nil }
        at += 1
        return bytes[at - 1] != end
    }
    private mutating func blank() {
        while at < bytes.count, Self.isBlank(bytes[at]) { at += 1 }
    }
    private static func isBlank(_ byte: UInt8) -> Bool { byte == 32 || byte == 10 || byte == 13 || byte == 9 }
    /// Past a string. The long ones are most of a request: the next quote is looked for at once.
    private mutating func string() -> Bool {
        guard at < bytes.count, bytes[at] == UInt8(ascii: "\""), let base = bytes.baseAddress else { return false }
        at += 1
        while at < bytes.count {
            guard let found = memchr(base + at, 34, bytes.count - at) else { return false }
            let quote = UnsafePointer(found.assumingMemoryBound(to: UInt8.self)) - base
            var slashes = 0
            while quote - 1 - slashes >= at, bytes[quote - 1 - slashes] == UInt8(ascii: "\\") { slashes += 1 }
            at = quote + 1
            if slashes % 2 == 0 { return true }
        }
        return false
    }
    private mutating func skip(_ depth: Int) -> Bool {
        guard at < bytes.count, depth < Self.deepest else { return false }
        switch bytes[at] {
        case UInt8(ascii: "\""): return string()
        case UInt8(ascii: "{"):
            at += 1
            blank()
            if at < bytes.count, bytes[at] == UInt8(ascii: "}") { at += 1; return true }
            while true {
                blank()
                guard string() else { return false }
                blank()
                guard at < bytes.count, bytes[at] == UInt8(ascii: ":") else { return false }
                at += 1
                blank()
                guard skip(depth + 1), let more = next(UInt8(ascii: "}")) else { return false }
                if !more { return true }
            }
        case UInt8(ascii: "["):
            at += 1
            blank()
            if at < bytes.count, bytes[at] == UInt8(ascii: "]") { at += 1; return true }
            while true {
                blank()
                guard skip(depth + 1), let more = next(UInt8(ascii: "]")) else { return false }
                if !more { return true }
            }
        default:
            let from = at
            // The letters, digits and signs that a number or a word can have.
            while at < bytes.count, bytes[at] == 43 || bytes[at] == 45 || bytes[at] == 46 || (48 ... 57).contains(bytes[at]) || (65 ... 90).contains(bytes[at]) || (97 ... 122).contains(bytes[at]) { at += 1 }
            let word = String(decoding: bytes[from ..< at], as: UTF8.self)
            return ["true", "false", "null"].contains(word) || word.wholeMatch(of: /-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) != nil
        }
    }

    // MARK: Pictures

    typealias Edit = (range: Range<Int>, words: [UInt8])
    /// The parts of messages that name a picture, a recording or a file by an address, each with what stands there instead. Nil when it can't be read.
    /// `tools`: sees to a list of tools that stands among them. Nil from it when that one can't be read, and no words where it stays.
    func pictures(_ range: Range<Int>, tools: (Range<Int>) -> Edit?) -> [Edit]? {
        var edits: [Edit] = []
        guard look(range, 0, tools, &edits) != nil else { return nil }
        return edits
    }
    /// Whether an address stands in this value, outside a part that has been seen to. Nil when it can't be read.
    private func look(_ range: Range<Int>, _ depth: Int, _ tools: (Range<Int>) -> Edit?, _ edits: inout [Edit]) -> Bool? {
        guard depth < Self.deepest else { return nil }
        switch first(range) {
        case UInt8(ascii: "\"")?: return address(range)
        case UInt8(ascii: "[")?:
            guard let parts = elements(range) else { return nil }
            var there = false
            for part in parts {
                guard let found = look(part, depth + 1, tools, &edits) else { return nil }
                there = there || found
            }
            return there
        case UInt8(ascii: "{")?:
            var reader = self
            reader.at = range.lowerBound
            guard let members = reader.members(0), let named = Self.named(members) else { return nil }
            let kind = named["type"].flatMap { text($0) }?.lowercased() ?? ""
            // What a tool was called with is the tool's, and text is text, whatever stands in it.
            if ["text", "input_text", "output_text", "tool_use", "function_call", "custom_tool_call", "thinking", "reasoning"].contains(kind) { return false }
            var there = false
            for member in members where !["arguments", "text", "title", "context", "name", "filename", "tool_calls"].contains(member.name) {
                if member.name == "tools", first(member.value) == UInt8(ascii: "[") {
                    guard let edit = tools(member.value) else { return nil }
                    if !edit.words.isEmpty { edits.append(edit) }
                    continue
                }
                guard let found = look(member.value, depth + 1, tools, &edits) else { return nil }
                there = there || found
            }
            guard there else { return false }
            let media = ["image", "picture", "video", "audio", "file", "document", "media"]
            guard media.contains(where: { word in kind.contains(word) || members.contains { $0.name.lowercased().contains(word) } }) else {
                // Not a picture itself, but it may be the inside of one: `"image_url": {"url": …}`.
                return members.contains { ["role", "content"].contains($0.name) } ? false : true
            }
            let part = kind.hasPrefix("input_") ? "input_text" : "text"
            edits.append((range, Array("{\"type\":\"\(part)\",\"text\":".utf8) + EngineAsk.quoted("[A picture or file at an address was left out: this chat's model gets only what is in the message.]") + [UInt8(ascii: "}")]))
            return false
        default: return false
        }
    }
    /// Whether a string is an address of any kind but `data:`, which holds the picture itself.
    private func address(_ range: Range<Int>) -> Bool {
        let start = Array(bytes[range].prefix(400))
        // An escape cut in two at the end reads as none: the beginning is what counts.
        var cut = start.dropFirst()
        if range.count <= 400 { cut = cut.dropLast() }
        guard let head = cut.first, head != UInt8(ascii: "\"") else { return false }
        var word = "", index = cut.startIndex
        while index < cut.endIndex, word.count < 40 {
            var letter = cut[index]
            index += 1
            if letter == UInt8(ascii: "\\"), index < cut.endIndex {
                letter = cut[index]
                index += 1
                if letter == UInt8(ascii: "u"), index + 4 <= cut.endIndex, let code = UInt32(String(decoding: cut[index ..< index + 4], as: UTF8.self), radix: 16) {
                    index += 4
                    letter = code < 128 ? UInt8(code) : 0
                } else if [UInt8(ascii: "n"), UInt8(ascii: "t"), UInt8(ascii: "r"), UInt8(ascii: "f"), UInt8(ascii: "b")].contains(letter) { letter = 32 }
            }
            if word.isEmpty, letter <= 32 { continue }
            word.append(Character(UnicodeScalar(letter)))
        }
        let low = word.lowercased()
        return !low.hasPrefix("data:") && low.prefix(while: { $0 != "/" }).wholeMatch(of: /[a-z][a-z0-9+.\-]*:/) != nil
    }

    // MARK: Schemas

    /// A schema may point into itself and nowhere else: all of it has to be in the request. A pointer to anything else gets the name of a
    /// remark, which nobody follows; the rest of the schema counts as before. So does a name that a schema gives itself. Nil when it can't be
    /// read, or where a pointer stands in a text of its own.
    func schemas(_ range: Range<Int>, named name: String) -> [Edit]? {
        var edits: [Edit] = []
        return seek(range, name, 0, &edits) ? edits : nil
    }
    private static let remark = Array("\"$comment\"".utf8)
    private func seek(_ range: Range<Int>, _ name: String, _ depth: Int, _ edits: inout [Edit]) -> Bool {
        guard depth < Self.deepest else { return false }
        switch first(range) {
        case UInt8(ascii: "\"")?: return !Self.written.contains(name) || plain(range)
        case UInt8(ascii: "[")?:
            guard let parts = elements(range) else { return false }
            return parts.allSatisfy { seek($0, name, depth + 1, &edits) }
        case UInt8(ascii: "{")?:
            var reader = self
            reader.at = range.lowerBound
            guard let members = reader.members(0) else { return false }
            for member in members {
                if first(member.value) == UInt8(ascii: "\""), leads(member.name, member.value) { edits.append((member.key, Self.remark)); continue }
                guard seek(member.value, member.name, depth + 1, &edits) else { return false }
            }
            return true
        default: return true
        }
    }
    /// Whether a member of a schema leads out of it. Its value is a text.
    private func leads(_ name: String, _ value: Range<Int>) -> Bool {
        let text = self.text(value) ?? "?"
        switch name.lowercased() {
        case "$ref", "$dynamicref", "$recursiveref", "$id": return text.utf8.first != 35
        // The older name of the same, and a word that much else has.
        case "id": return text.utf8.contains(58) || text.utf8.first == 47 || text.utf8.first == 92
        // Which rules it goes by: every reader has the ones of this place, and MCP servers send them.
        case "$schema": return text.wholeMatch(of: /https?:\/\/json-schema\.org\/[A-Za-z0-9\/.\-]*#?/) == nil
        default: return false
        }
    }
    /// The members that can have a schema or a grammar as a text.
    private static let written: Set<String> = ["schema", "json_schema", "guided_json", "grammar", "guided_grammar", "ebnf", "definition", "format", "parameters", "input_schema"]
    /// Whether a text has no pointer in it that leads anywhere.
    private func plain(_ range: Range<Int>) -> Bool {
        guard let text = self.text(range) else { return false }
        let low = text.lowercased()
        if ["$ref", "$dynamicref", "$recursiveref", "$id", "\\u0024"].contains(where: low.contains) { return false }
        guard low.contains("{"), let from = low.firstIndex(where: { !$0.isWhitespace }), low[from] == "{" else { return true }
        return Array(text.utf8).withUnsafeBufferPointer { bytes in
            var inner = JSONBytes(bytes)
            // What isn't JSON is a grammar.
            guard inner.whole() != nil else { return true }
            let start = bytes.firstIndex(of: UInt8(ascii: "{")) ?? 0, end = (bytes.lastIndex(of: UInt8(ascii: "}")) ?? start) + 1
            return inner.schemas(start ..< end, named: "")?.isEmpty == true
        }
    }
    /// The bytes of a part with the edits in it.
    func with(_ edits: [Edit], in range: Range<Int>) -> [UInt8] {
        var made: [UInt8] = [], from = range.lowerBound
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) where edit.range.lowerBound >= from {
            made += bytes[from ..< edit.range.lowerBound]
            made += edit.words
            from = edit.range.upperBound
        }
        return made + bytes[from ..< range.upperBound]
    }
}
