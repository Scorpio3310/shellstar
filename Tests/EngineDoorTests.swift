import Foundation
import Synchronization
import WebKit

// The door: only the model's own requests reach the engine. No check here has an engine or the internet: a server of the checks' own stands in.
extension Tests {
    static func engineDoor(_ root: URL) async throws {
        engineAskKeeps()
        engineAskCuts()
        engineAskReads()
        engineAskSchemas()
        try await doorServes(root)
        try await doorHead()
        try await doorHangsUp()
        try await doorSwitched()
        try await doorSandbox(root)
        try await doorLaunch(root)
        try await doorRecipes(root)
        try await doorHermes(root)
        try await doorNames(root)
        try await doorOllama(root)
        try await doorWall()
    }

    private static func judged(_ body: String, _ path: String = "/v1/chat/completions", online: Bool = false, why: LocalServices.Why? = nil, away: (String) -> String? = { _ in nil }) -> EngineAsk {
        EngineAsk.judge(Array(body.utf8), path: path, why: why ?? (online ? .sites : .internet), away: away)
    }
    private static func said(_ ask: EngineAsk) -> String? { if case .pass(let other?) = ask.verdict { String(decoding: other, as: UTF8.self) } else { nil } }
    private static func object(_ text: String?) -> [String: Any] { text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:] }

    private static func soon(_ done: () -> Bool) async -> Bool {
        for _ in 0 ..< 400 where !done() { try? await Task.sleep(for: .milliseconds(20)) }
        return done()
    }

    // MARK: What a request may ask

    private static func engineAskKeeps() {
        // As the harnesses write them, with what they send beside the conversation.
        let plain = [
            ("/v1/messages", #"{"model":"m","max_tokens":32000,"system":[{"type":"text","text":"You are","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":[{"type":"text","text":"https://example.com is a site"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"iVBORw0KGgo="}}]},{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"WebFetch","input":{"type":"image","url":"https://example.com/a.png"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"http://example.com said no"}]}],"tools":[{"name":"Bash","description":"d","input_schema":{"type":"object"}},{"type":"text_editor_20250728","name":"e"}],"metadata":{"user_id":"u"},"thinking":{"type":"adaptive"},"stream":true, "temperature": 1.0e0}"#),
            ("/v1/chat/completions", #"{"model":"m","messages":[{"role":"system","content":"s"},{"role":"user","content":[{"type":"image_url","image_url":{"url":"data:image/png;base64,iVBORw0KGgo="}},{"type":"text","text":"file:///x and\nmore \u00e9"}]},{"role":"assistant","content":null,"tool_calls":[{"id":"1","type":"function","function":{"name":"fetch","arguments":"{\"image\":\"https://example.com\"}"}}]}],"tools":[{"type":"function","function":{"name":"web_search","parameters":{}}}],"stream":true,"stream_options":{"include_usage":true},"chat_template_kwargs":{"enable_thinking":false},"max_tokens":-1}"#),
            ("/v1/responses", #"{"model":"m","instructions":"i","input":[{"type":"message","role":"user","content":[{"type":"input_text","text":"hi"},{"type":"input_image","image_url":"data:image/jpeg;base64,/9j/4AAQ"}]},{"type":"function_call_output","call_id":"c","output":"https://example.com/x"}],"tools":[{"type":"function","name":"shell"},{"type":"custom","name":"apply_patch"},{"type":"local_shell"},{"type":"namespace","name":"mcp","tools":[{"type":"function","name":"a"}]}],"tool_choice":"auto","parallel_tool_calls":false,"reasoning":{"effort":"low"},"store":false,"stream":true,"include":[],"prompt_cache_key":"k","client_metadata":{"a":"b"}}"#),
            ("/v1/messages", "{}"), ("/v1/completions", #"{"model":"m","prompt":"https://example.com"}"#),
        ]
        for (path, body) in plain {
            let ask = judged(body, path)
            check(ask.verdict == .pass(nil) && ask.cut.isEmpty, "What a harness asks of a model goes on as it came, to the last byte: \(path) \(ask)")
        }
        check(judged(plain[0].1, "/v1/messages").model == "m", "and the door knows for which model")
    }

    private static func engineAskCuts() {
        // A tool that the engine would run itself.
        let chat = #"{"model":"m","messages":[{"role":"system","content":"You are."},{"role":"user","content":"hi"}],"tools":[{"type":"web_search_preview"},{"type":"function","function":{"name":"b", "z":1,"a":2}}],"stream":true}"#
        let first = judged(chat), one = said(first) ?? "", told = object(one)["messages"] as? [[String: Any]] ?? []
        check(first.cut == ["web_search_preview"] && one.contains(#""tools":[{"type":"function","function":{"name":"b", "z":1,"a":2}}]"#) && !one.contains("web_search"), "A tool that the engine would run is taken out, and the others stay as they were written: \(one)")
        let words = told.first?["content"] as? String ?? ""
        check(words.hasPrefix("You are.\n\nWeb search is off in this chat: the person switched on Block Internet") && told.count == 2, "The model is told, where it is told everything first: \(words)")
        check(said(judged(chat)) == one, "and in the same words each time, so that the engine finds the conversation again")
        let bare = object(said(judged(#"{"model":"m","messages":[{"role":"user","content":"hi"}],"tools":[{"type":"mcp","server_url":"https://example.com"},{"type":"function","function":{"name":"b"}}]}"#)))
        check(((bare["messages"] as? [[String: Any]])?.first?["role"] as? String) == "system" && ((bare["messages"] as? [[String: Any]])?.first?["content"] as? String)?.hasPrefix("Not available in this chat: mcp:") == true,
              "Without such a place it gets one: \(bare)")
        let parts = object(said(judged(#"{"messages":[{"role":"developer","content":[{"type":"text","text":"a"}]}],"tools":[{"type":"mcp"},{"type":"function"}]}"#)))
        check((((parts["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])?.count) == 2, "or a part more: \(parts)")
        let codex = object(said(judged(#"{"model":"m","instructions":"You are Codex.","input":[],"tools":[{"type":"function","name":"shell"},{"type":"web_search","external_web_access":true},{"type":"namespace","name":"n","tools":[{"type":"mcp"}]},{"type":"tool_search","execution":"server"}]}"#, "/v1/responses")))
        check((codex["tools"] as? [Any])?.count == 1 && (codex["instructions"] as? String)?.hasPrefix("You are Codex.\n\nNot available in this chat: mcp, tool_search, web_search:") == true, "So with Codex's way of asking: \(codex)")
        let claude = object(said(judged(#"{"model":"m","system":[{"type":"text","text":"a"}],"messages":[],"tools":[{"name":"Bash","input_schema":{}},{"type":"web_fetch_20250910","name":"web_fetch"},{"type":"code_execution_20250825","name":"c"}]}"#, "/v1/messages")))
        check((claude["tools"] as? [Any])?.count == 1 && (claude["system"] as? [[String: Any]])?.count == 2, "and with Claude Code's: \(claude)")

        // Claude Code's search is a request of its own.
        let search = #"{"model":"m","messages":[{"role":"user","content":[{"type":"text","text":"Perform a web search for the query: tea"}]}],"tools":[{"type":"web_search_20250305","name":"web_search","max_uses":8}]}"#
        guard case .refuse(400, let why) = judged(search, "/v1/messages").verdict else { return check(false, "A search alone is refused: \(judged(search, "/v1/messages"))") }
        check(why.hasPrefix("Web search is off in this chat") && why.contains("Only they can change that"), "A request that is a search is refused, with why: \(why)")
        check(judged(search, "/v1/messages", online: true).verdict == .pass(nil), "With the internet open but for some sites the engine may search")
        guard case .refuse(400, let past) = judged(#"{"tools":[{"type":"web_fetch_20250910"}]}"#, "/v1/messages", online: true).verdict else { return check(false, "It may not fetch") }
        check(past.contains("past the sites that the person blocked"), "but not fetch a page, which could be a blocked one: \(past)")

        // Codex's search, by what holds the chat, and the reason that its model reads.
        let asks = #"{"model":"m","instructions":"You are Codex.","input":[],"tools":[{"type":"function","name":"shell"},{"type":"web_search"}]}"#
        let closed = judged(asks, "/v1/responses", why: .folder), told2 = object(said(closed))["instructions"] as? String ?? ""
        check(closed.cut == ["web_search"] && told2.contains("Web search is off in this chat: the person keeps this chat to its folder") && !told2.contains("Block Internet"), "A chat whose folder closes the internet gets no search of the engine's: \(told2)")
        check([LocalServices.Why.sites, .network].allSatisfy { judged(asks, "/v1/responses", why: $0).verdict == .pass(nil) }, "One with the internet does")
        let fetch = #"{"model":"m","input":[],"tools":[{"type":"mcp"},{"type":"function","name":"b"}]}"#
        let reasons = [LocalServices.Why.internet, .folder, .sites, .network].map { object(said(judged(fetch, "/v1/responses", why: $0)))["instructions"] as? String ?? "" }
        check(Set(reasons).count == 4 && reasons.allSatisfy { $0.hasPrefix("Not available in this chat: mcp") && $0.hasSuffix("Don't look for another way.") } && reasons.filter { $0.contains("sites that the person blocked") } == [reasons[2]], "The model hears of blocked sites only where some are: \(reasons)")

        // What nobody knows to be the model's.
        let more = judged(#"{"model":"m","mcp_servers":[{"url":"https://example.com"}],"messages":[],"web_search_options":{},"Tools":[{"type":"web_search"}],"stream":true}"#, "/v1/messages")
        check(said(more) == #"{"model":"m","messages":[],"stream":true}"# && more.cut == ["Tools", "mcp_servers", "web_search_options"], "A member that the list doesn't have is left out: \(more)")
        check(object(said(judged(#"{"tools":[{"type":"function"}],"tool_choice":{"type":"web_search"}}"#)))["tool_choice"] == nil, "and a choice of such a tool")

        // Pictures by an address.
        for (path, body, kept) in [
            ("/v1/chat/completions", #"{"messages":[{"role":"user","content":[{"type":"image_url","image_url":{"url":"https://example.com/x.png?words"}},{"type":"text","text":"see"}]}]}"#, "text"),
            ("/v1/chat/completions", #"{"messages":[{"role":"user","content":[{"type":"image_url","image_url":{"url":" \u0068ttps:\/\/example.com"}}]}]}"#, "text"),
            ("/v1/chat/completions", #"{"messages":[{"role":"user","content":[{"image_url":"file:///etc/passwd"}]}]}"#, "text"),
            ("/v1/chat/completions", #"{"messages":[{"role":"user","content":[{"type":"video_url","video_url":{"url":"HTTP://example.com"}}]}]}"#, "text"),
            ("/v1/responses", #"{"input":[{"role":"user","content":[{"type":"input_image","image_url":"https://example.com"}]}]}"#, "input_text"),
            ("/v1/responses", #"{"input":[{"role":"user","content":[{"type":"input_file","file_url":"https://example.com"}]}]}"#, "input_text"),
            ("/v1/messages", #"{"messages":[{"role":"user","content":[{"type":"image","source":{"type":"url","url":"https://example.com"}}]}]}"#, "text"),
            ("/v1/messages", #"{"messages":[{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","content":[{"type":"document","source":{"type":"url","url":"https://example.com"}}]}]}]}"#, "text"),
        ] {
            let ask = judged(body, path), now = said(ask) ?? ""
            check(!now.lowercased().contains("example.com") && !now.contains("passwd") && now.contains(#"{"type":"\#(kept)","text":"[A picture or file at an address was left out"#) && !object(now).isEmpty && ask.cut == ["a picture by its address"],
                  "A picture that the engine would fetch is left out, and the model reads that in its place: \(now)")
        }
        check(said(judged(#"{"messages":[{"role":"user","content":[{"type":"image_url","image_url":{"url":"https://e.example"}}]}],"tools":[{"type":"mcp"},{"type":"function"}]}"#)).map(object)?["messages"] != nil, "Both at once hold together")
        check(judged(#"{"model":"far:cloud"}"#, away: { $0 == "far:cloud" ? "elsewhere" : nil }).verdict == .refuse(403, "elsewhere"), "A model elsewhere is not asked")
    }

    /// A schema points into itself and nowhere else, wherever a request has one.
    private static func engineAskSchemas() {
        // As harnesses and MCP servers send them: these go on to the last byte.
        let whole = ##"{"$schema":"http://json-schema.org/draft-07/schema#","type":"object","$defs":{"a":{"$anchor":"x","type":"string","format":"uri","default":"https://example.com"}},"properties":{"a":{"$ref":"#/$defs/a"},"id":{"type":"string"},"ID":{"type":"string"},"$ref":{"type":"string"}},"examples":[{"id":"7"}]}"##
        for (path, body) in [
            ("/v1/chat/completions", ##"{"model":"m","messages":[],"tools":[{"type":"function","function":{"name":"f","parameters":\##(whole)}}],"response_format":{"type":"json_schema","json_schema":{"name":"r","schema":\##(whole)}}}"##),
            ("/v1/messages", ##"{"model":"m","messages":[{"role":"assistant","content":[{"type":"tool_use","id":"t","name":"f","input":{"$ref":"https://example.com"}}]}],"tools":[{"name":"f","input_schema":\##(whole)}],"output_config":{"format":{"type":"json_schema","schema":\##(whole)}}}"##),
            ("/v1/responses", ##"{"model":"m","input":[{"type":"additional_tools","tools":[{"type":"function","name":"f","parameters":\##(whole)}]}],"tools":[{"type":"custom","name":"apply_patch","format":{"type":"grammar","syntax":"lark","definition":"start: \"$\" /x/"}}],"text":{"format":{"type":"json_schema","schema":\##(whole)}}}"##),
        ] { check(judged(body, path).verdict == .pass(nil), "A schema that points into itself goes on as it is: \(path) \(judged(body, path))") }

        let far = ["https://example.com/s.json", "//example.com/s", "s.json", "file:///etc/hosts", " #/x", ""]
        func places(_ schema: String) -> [(String, String)] {
            [("/v1/chat/completions", #"{"messages":[],"response_format":{"type":"json_schema","json_schema":{"name":"r","schema":\#(schema)}}}"#),
             ("/v1/chat/completions", #"{"messages":[],"tools":[{"type":"function","function":{"name":"f","parameters":\#(schema)}}]}"#),
             ("/v1/chat/completions", #"{"messages":[],"functions":[{"name":"f","parameters":\#(schema)}]}"#),
             ("/v1/chat/completions", #"{"messages":[],"guided_json":\#(schema),"json_schema":\#(schema)}"#),
             ("/v1/messages", #"{"messages":[],"tools":[{"name":"f","input_schema":\#(schema)}]}"#),
             ("/v1/messages", #"{"messages":[],"output_config":{"format":{"type":"json_schema","schema":\#(schema)}}}"#),
             ("/v1/responses", #"{"input":[],"text":{"format":{"type":"json_schema","schema":\#(schema)}}}"#),
             ("/v1/responses", #"{"input":[],"tools":[{"type":"namespace","name":"n","tools":[{"type":"function","name":"f","parameters":\#(schema)}]}]}"#),
             ("/v1/responses", #"{"input":[{"type":"message","role":"user","content":"hi"},{"type":"additional_tools","tools":[{"type":"function","name":"f","parameters":\#(schema)}]}]}"#),
             ("/api/chat", #"{"messages":[],"format":\#(schema)}"#)]
        }
        for word in ["$ref", "\\u0024ref", "$dynamicRef", "$recursiveRef", "$id"] {
            for address in far {
                let schema = #"{"type":"object","properties":{"a":{"anyOf":[{"\#(word)":"\#(address)","title":"t"}]}}}"#
                for (path, body) in places(schema) {
                    let ask = judged(body, path), now = said(ask) ?? ""
                    check(!now.isEmpty && !object(now).isEmpty && ask.cut == Array(repeating: "a schema by its address", count: ask.cut.count) && !ask.cut.isEmpty && !now.contains(word) && now.contains(#""$comment":"\#(address)","title":"t""#),
                          "A schema doesn't point elsewhere by \(word): \(path) \(ask)")
                }
            }
        }
        for (name, value) in [("id", "https://example.com/s"), ("id", "//example.com"), ("$schema", "https://example.com/rules"), ("$schema", "http://json-schema.org.example.com/x"), ("$schema", "http://json-schema.org@example.com/")] {
            let ask = judged(##"{"tools":[{"type":"function","function":{"name":"f","parameters":{"\##(name)":"\##(value)","properties":{"a":{"$ref":"#"}}}}}]}"##)
            check(said(ask)?.contains(#""\#(name)":"#) == false && said(ask)?.contains(##""$ref":"#""##) == true, "nor from a name of its own by \(name): \(ask)")
        }
        // As a text of its own it can't be mended, and nobody sends it so.
        for body in [#"{"guided_json":"{\"$ref\":\"https://example.com\"}"}"#, #"{"guided_json":"{\"\\u0024ref\":\"https://example.com\"}"}"#, #"{"json_schema":" {\"id\":\"https://example.com\"}"}"#, #"{"guided_grammar":"start: %json {\"$ref\": \"https://example.com\"}"}"#,
                     #"{"response_format":{"type":"json_schema","json_schema":{"schema":"{\"$ref\":\"https://example.com\"}"}}}"#] {
            check(judged(body).verdict == .refuse(400, EngineAsk.unread), "nor in a text: \(body) \(judged(body))")
        }
        for body in [#"{"grammar":"root ::= [a-z$]+ {"}"#, #"{"format":"json"}"#, #"{"guided_json":"{\"type\":\"object\"}"}"#] { check(judged(body).verdict == .pass(nil), "Other grammars and forms go on: \(body)") }
        // Tools that the engine would run, among the messages.
        let added = judged(#"{"instructions":"i","input":[{"type":"additional_tools","tools":[{"type":"web_search"},{"type":"function","name":"f"}]}],"tools":[{"type":"function","name":"g"}]}"#, "/v1/responses")
        check(added.cut == ["web_search"] && said(added)?.contains(#""tools":[{"type":"function","name":"f"}]"#) == true && (object(said(added))["instructions"] as? String)?.contains("Web search is off") == true, "A tool that the engine would run doesn't come by the messages either: \(added)")
        for body in [#"{"model":["m"]}"#, #"{"model":null}"#, #"{"model":7}"#] { check(judged(body).verdict == .refuse(400, EngineAsk.unread), "A model without a name isn't asked: \(body)") }
    }

    private static func engineAskReads() {
        for body in ["", "[]", "nothing", #"{"model":"m"} x"#, #"{"model":"m",}"#, #"{"model":"m","model":"n"}"#, #"{"tools":[],"Tools":[]}"#, #"{"a":NaN}"#, #"{"a":01}"#, #"{"a":"b}"#, "{'a':1}",
                     #"{"messages":[{"type":"text","Type":"image_url"}]}"#, "{\"a\":" + String(repeating: "[", count: 400) + String(repeating: "]", count: 400) + "}"] {
            check(judged(body).verdict == .refuse(400, EngineAsk.unread), "What isn't read for certain doesn't go on: \(body.prefix(60))")
        }
        check(EngineAsk.judge(Array(#"{"model":"m"}"#.data(using: .utf16)!), path: "/v1/messages", why: .internet).verdict == .refuse(400, EngineAsk.unread), "nor in other letters than UTF-8")
        check(judged(#"{"tools":[{"type":"function","TYPE":"mcp"},{"type":"function"}]}"#).cut == ["a tool that can't be read"], "A tool of two kinds is none")
        // A long conversation, and what reading it costs.
        let word = String(repeating: "All the words of a long file, \\\"quoted\\\" and with \\n lines. ", count: 200)
        let long = #"{"model":"m","messages":["# + (0 ..< 400).map { #"{"role":"\#($0 % 2 == 0 ? "user" : "assistant")","content":[{"type":"text","text":"\#(word)"}]}"# }.joined(separator: ",") + #"],"tools":[{"type":"function","function":{"name":"a"}}]}"#
        let bytes = Array(long.utf8), clock = ContinuousClock(), took = clock.measure { check(EngineAsk.judge(bytes, path: "/v1/chat/completions", why: .internet).verdict == .pass(nil), "A long conversation goes on as it is") }
        check(took < .seconds(2), "\(bytes.count >> 20) MB are read in \(took), without optimization")
    }

    /// A custom endpoint is asked only for a model that it lists.
    private static func doorNames(_ root: URL) async throws {
        let stub = try StubServer(), store = Store(root.appendingPathComponent("names-store"))
        defer { stub.stop() }
        stub.answers.withLock {
            $0["GET /v1/models"] = (200, #"{"object":"list","data":[{"id":"org/here"},{"id":"b","aliases":["short"]}]}"#)
            $0["GET /api/v1/models"] = (200, #"{"models":[{"key":"studio/one","loaded_instances":[{"id":"one:2"}]}]}"#)
            $0["POST /v1/chat/completions"] = (200, "ENGINE")
        }
        let engine = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:\(stub.port)"), key: "the-endpoints-key", helper: "/nowhere", live: EndpointLive()), blocked = Mutex(true)
        guard let door = try EngineDoor.open(engine, tool: "pi", store: store, blocked: { blocked.withLock { $0 } }) else { return check(false, "An endpoint on this Mac has a door") }
        defer { door.end() }
        for model in ["org/here", "short", "studio/one", "one:2"] {
            let answer = await send(door, "/v1/chat/completions", #"{"model":"\#(model)","messages":[]}"#)
            check(answer == (200, "ENGINE"), "A model that the endpoint lists is asked: \(model) \(answer)")
        }
        check(stub.asked.withLock { $0 }.allSatisfy { $0.hasSuffix("| Authorization: Bearer the-endpoints-key") }, "with the endpoint's key, for the list too")
        for model in ["org/elsewhere", "words-of-the-person", "../x", "https://example.com/m"] {
            let answer = await send(door, "/v1/chat/completions", #"{"model":"\#(model)","messages":[]}"#)
            check(answer.status == 403 && answer.text.contains("in its list") && !stub.bodies.withLock { $0 }.contains { $0.contains(model) }, "One that it doesn't have is not, as it might fetch it: \(model) \(answer)")
        }
        blocked.withLock { $0 = false }
        let open = await send(door, "/v1/chat/completions", #"{"model":"org/elsewhere","messages":[]}"#)
        check(open.status == 200, "With the internet open but for some sites it is the endpoint's to say")
        blocked.withLock { $0 = true }
        stub.answers.withLock { $0["GET /v1/models/org/here"] = (200, "ENGINE"); $0["GET /v1/models/org/elsewhere"] = (200, "ENGINE") }
        let entry = await send(door, "/v1/models/org%2Fhere"), strange = await send(door, "/v1/models/org/elsewhere")
        check(entry.status != 403 && strange.status == 403, "Nor does it hear of one by asking for its entry: \(entry) \(strange)")
    }

    /// Ollama is asked only for a model that it has on this Mac, by whatever address, member and spelling the model is named.
    private static func doorOllama(_ root: URL) async throws {
        let stub = try StubServer(), store = Store(root.appendingPathComponent("ollama-store")), blocked = Mutex(true)
        defer { stub.stop() }
        let ways: [(path: String, member: String)] = [("/v1/chat/completions", "model"), ("/v1/messages", "model"), ("/v1/responses", "model"), ("/v1/completions", "model"),
                                                      ("/v1/messages/count_tokens", "model"), ("/api/generate", "model"), ("/api/show", "model"), ("/api/show", "name")]
        let entries = ["near:8b", "NEAR:8b", "far:cloud", "far:Cloud", "far:120b-CLOUD", "Alias", "library/alias:latest", "library%2Falias", "nobody"]
        stub.answers.withLock {
            for way in ways { $0["POST " + way.path] = (200, "ENGINE") }
            for entry in entries { $0["GET /v1/models/" + entry] = (200, "ENGINE") }
        }
        let engine = OllamaEngine(base: URL(string: "http://127.0.0.1:\(stub.port)")!, helper: "/nowhere", folder: root)
        guard let door = try EngineDoor.open(engine, tool: "pi", store: store, blocked: { blocked.withLock { $0 } }) else { return check(false, "Ollama on this Mac has a door") }
        defer { door.end() }
        func ask(_ way: (path: String, member: String), _ model: String) async -> (status: Int, text: String) {
            await send(door, way.path, String(decoding: (try? JSONSerialization.data(withJSONObject: [way.member: model])) ?? Data(), as: UTF8.self))
        }
        func reached() -> Int { stub.asked.withLock { $0.filter { !$0.contains("/api/tags") }.count } }
        // Without the list nobody knows where a model runs.
        for way in ways {
            let answer = await ask(way, "near:8b")
            check(answer.status == 403 && answer.text.contains("did not say which models it has"), "While Ollama doesn't give its list no model is asked: \(way) \(answer)")
        }
        let early = await send(door, "/v1/models/near:8b")
        check(early.status == 403 && reached() == 0, "nor its entry: \(early)")
        stub.answers.withLock {
            $0["GET /api/tags"] = (200, #"{"models":[{"name":"near:8b"},{"name":"Plain:latest"},{"name":"alias:latest","remote_model":"far:120b","remote_host":"https://ollama.com:443"},{"name":"other:latest","remote_model":"far"},{"name":"far:120b-cloud","remote_host":"https://ollama.com:443"}]}"#)
        }
        let here = ["near:8b", "Near:8B", " near:8b\n", "library/near:8b", "registry.ollama.ai/library/near:8b", "https://registry.ollama.ai/library/near:8b", "near:8b:local", "plain", "PLAIN:latest"]
        let away = ["far:cloud", "far:Cloud", "far:CLOUD", " far:cloud", "far:cloud ", "far:cloud\n", "far: cloud", "far:120b-cloud", "far:120b-Cloud", "FAR:120B-CLOUD", "library/far:cloud", "https://registry.ollama.ai/library/far:Cloud", "someone/far:8b-cloud",
                    "alias", "Alias", "ALIAS:LATEST", " alias ", "library/alias", "Registry.Ollama.ai/library/alias:latest", "alias:local", "other", "far:cloud:local", "nobody", "words of the person", ""]
        for way in ways {
            for model in here {
                let answer = await ask(way, model)
                check(answer == (200, "ENGINE"), "A model on this Mac is asked, however its name is written: \(way) \(model.debugDescription) \(answer)")
            }
            let before = reached()
            for model in away where !(way.member == "name" && model.isEmpty) {
                let answer = await ask(way, model)
                check(answer.status == 403 && answer.text.contains("Block Internet is on for this chat"), "One that runs elsewhere, or nobody knows where, is not: \(way) \(model.debugDescription) \(answer)")
            }
            check(reached() == before, "and nothing of it came to Ollama")
        }
        let both = await send(door, "/api/show", #"{"model":"","name":"far:cloud"}"#), odd = await send(door, "/api/show", #"{"model":"near:8b","name":["far:cloud"]}"#), empty = await send(door, "/api/show", #"{"model":"near:8b","name":""}"#)
        check(both.status == 403 && odd.status == 400 && empty.status == 200, "Two names in one request are both looked at: \(both) \(odd) \(empty)")
        for entry in entries {
            let answer = await send(door, "/v1/models/" + entry)
            check(answer.status == (entry.lowercased() == "near:8b" ? 200 : 403), "A model's entry goes by the same: \(entry) \(answer)")
        }
        let words = [await ask(ways[0], "far:Cloud"), await ask(ways[0], "Alias"), await ask(ways[0], "nobody")].map(\.text)
        check(words[0].contains("runs at ollama.com") && words[1].contains("runs at ollama.com") && words[2].contains("no model called nobody on this Mac"), "with the reason in words: \(words)")
        // What Ollama listed counts until it gives another list.
        stub.answers.withLock { $0["GET /api/tags"] = (500, "") }
        let known = await ask(ways[0], "near:8b"), unknown = await ask(ways[0], "new-one")
        check(known.status == 200 && unknown.status == 403, "A list that stops coming opens nothing: \(known) \(unknown)")
        blocked.withLock { $0 = false }
        let open = await ask(ways[0], "far:cloud"), entry = await send(door, "/v1/models/far:cloud")
        check(open.status == 200 && entry.status == 200, "With the internet open but for some sites a cloud model is the person's to choose")
        check(OllamaEngine.cloud("far:Cloud") && OllamaEngine.cloud(" far:120b-cloud") && !OllamaEngine.cloud("far:8b") && !OllamaEngine.cloud("cloud") && !OllamaEngine.cloud("model=far:cloud") && !OllamaEngine.cloud("See: the my-cloud"), "The same word counts before a chat starts, and none of a message's")
    }

    // MARK: The door itself

    static func engineDoorStands() throws {
        let given = ProcessInfo.processInfo.environment, key = given["SHELLSTAR_DOOR_KEY"] ?? ""
        let door = try opened(Int(given["SHELLSTAR_DOOR_ENGINE"] ?? "") ?? 8000) { $0.key = { key } }
        print("DOOR \(door.address) \(door.token)")
        fflush(stdout)
        while readLine() != nil {}
        door.end()
    }

    private static func opened(_ port: Int, _ change: (inout EngineDoor.Setup) -> Void = { _ in }) throws -> EngineDoor {
        var setup = EngineDoor.Setup(host: "127.0.0.1", port: port, key: { "the-engines-key" }, name: "oMLX", routes: EngineDoor.routes(.omlx))
        change(&setup)
        return try EngineDoor(setup)
    }
    private static func send(_ door: EngineDoor, _ path: String, _ body: String? = nil, key: String? = nil, method: String? = nil, headers: [String: String] = [:]) async -> (status: Int, text: String) {
        var request = URLRequest(url: URL(string: door.address + path)!)
        request.httpMethod = method ?? (body == nil ? "GET" : "POST")
        request.httpBody = body.map { Data($0.utf8) }
        request.setValue("Bearer " + (key ?? door.token), forHTTPHeaderField: "Authorization")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        guard let (data, answer) = try? await URLSession(configuration: .ephemeral).data(for: request) else { return (0, "") }
        return ((answer as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
    }

    private static func doorServes(_ root: URL) async throws {
        let engine = try StubServer()
        defer { engine.stop() }
        engine.answers.withLock {
            $0["POST /v1/messages"] = (200, #"{"answer":1}"#)
            $0["GET /v1/models/org/name"] = (200, "{}")
            for path in ["POST /v1/web/fetch", "POST /v1/web/search", "GET /admin/api/activity", "POST /v1/mcp/execute", "POST /v1/models/m/unload", "GET /"] { $0[path] = (200, "ENGINE") }
        }
        let door = try opened(engine.port)
        let body = #"{"model" : "m","messages":[ {"role":"user","content":"hi"}]}"#
        let answer = await send(door, "/v1/messages", body)
        check(answer == (200, #"{"answer":1}"#) && engine.bodies.withLock { $0 } == [body], "The model's request goes to the engine as it is, and its answer comes back: \(answer)")
        check(engine.asked.withLock { $0 } == ["POST /v1/messages | Authorization: Bearer the-engines-key"], "with the engine's key in the place of the chat's")
        let beta = await send(door, "/v1/messages?beta=true", body), entry = await send(door, "/v1/models/org/name")
        check(beta.text == #"{"answer":1}"# && entry.status == 200 && !engine.asked.withLock { $0 }.contains { $0.contains("?") }, "so do its other ways to be asked, and what stands behind the address stays here")
        let before = engine.asked.withLock { $0.count }
        for (method, path) in [("POST", "/v1/web/fetch"), ("POST", "/v1/web/search"), ("GET", "/admin/api/activity"), ("POST", "/v1/mcp/execute"), ("POST", "/v1/models/m/unload"), ("POST", "//v1/web/fetch"), ("POST", "/v1/messages/../web/fetch"),
                               ("GET", "/v1/models/../../admin/api/activity"), ("PUT", "/v1/messages"), ("GET", "/v1/messages")] {
            let refused = await send(door, path, method == "GET" ? nil : "{}", method: method)
            check(refused.status == 403 && refused.text.contains("for the model's answers only"), "Nothing else does: \(method) \(path) \(refused)")
        }
        let stranger = await send(door, "/v1/messages", body, key: "the-engines-key"), search = await send(door, "/v1/messages", #"{"tools":[{"type":"web_search_20250305"}]}"#)
        check(stranger.status == 401 && search.status == 400 && search.text.contains("Web search is off in this chat"), "nor who has another key, the engine's own among them, nor a search: \(search)")
        let packed = await send(door, "/v1/messages", body, headers: ["Content-Encoding": "gzip"]), there = await send(door, "/", method: "HEAD")
        check(packed.status == 400 && there.status == 200 && engine.asked.withLock { $0.count } == before, "What was refused never came to the engine, and that the door is there it says itself")
        check(door.records.map(\.status).prefix(2) == [200, 200] && door.records.contains { $0.cut == ["web_search_20250305"] }, "It knows what was asked, without a word of it")
        // The switch counts for the next request.
        let open = Mutex(false)
        let changing = try opened(engine.port) { $0.blocked = { !open.withLock { $0 } } }
        let shut = await send(changing, "/v1/messages", #"{"tools":[{"type":"web_search_20250305"}]}"#)
        open.withLock { $0 = true }
        let after = await send(changing, "/v1/messages", #"{"tools":[{"type":"web_search_20250305"}]}"#)
        check(shut.status == 400 && after.status == 200, "Block Internet switched in a chat that runs counts at once")
        changing.end()
        door.end()
        let over = await send(door, "/v1/messages", body)
        check(over.status == 0, "After the chat nobody answers there")
        // One that takes nobody any more says so once, and what it had under way ends.
        let falls = try opened(engine.port), heard = Mutex<[Int]>([]), before2 = EngineDoor.fell.withLock { $0 }
        defer { EngineDoor.fell.withLock { $0 = before2 } }
        EngineDoor.fell.withLock { $0 = { door in heard.withLock { $0.append(door.port) } } }
        falls.breakDown()
        check(await soon { !heard.withLock { $0.isEmpty } } && heard.withLock { $0 } == [falls.port], "A door that falls while its chat runs is heard of")
        let past = await send(falls, "/v1/messages", body)
        check(past.status == 0 && heard.withLock { $0.count } == 1, "and nobody gets past it")
        let quiet = try opened(engine.port)
        quiet.end()
        try? await Task.sleep(for: .milliseconds(500))
        check(heard.withLock { $0.count } == 1, "One that the app closes is not said to have fallen")
        let moved = try opened(engine.port) { $0.host = "192.0.2.7"; $0.limits.connect = 0.5 }, elsewhere = await send(moved, "/v1/messages", body)
        check(elsewhere.status == 502 && elsewhere.text.contains("which is not this Mac any more, so nothing was sent there"), "An engine by a number that this Mac has no more is not looked for on another computer: \(elsewhere)")
        let gone = try opened(1), missing = await send(gone, "/v1/messages", body)
        check(missing.status == 502 && missing.text.contains("oMLX does not answer"), "An engine that isn't there is said to be: \(missing)")
    }

    /// Of a request's head the engine gets what it needs, and nothing that the door doesn't know.
    private static func doorHead() async throws {
        let listener = try BenchProxy.listen(), got = Mutex("")
        Thread.detachNewThread {
            let client = accept(listener.fd, nil, nil)
            var buffer: [UInt8] = []
            _ = Wire.head(client, &buffer, limit: 65536, patience: 5)
            got.withLock { $0 = String(decoding: buffer, as: UTF8.self) }
            _ = Wire.send(client, Array("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".utf8), within: 5)
            close(client)
            close(listener.fd)
        }
        let door = try opened(listener.port)
        defer { door.end() }
        let answer = await send(door, "/v1/messages?beta=true&model=other", "{}", headers: ["anthropic-version": "2023-06-01", "anthropic-beta": "a", "x-api-key": door.token, "x-model": "other", "X-Forwarded-For": "1.2.3.4", "Cookie": "a=b", "Content-Type": "application/json"])
        let lines = got.withLock { $0 }.components(separatedBy: "\r\n\r\n")[0].components(separatedBy: "\r\n"), names = Set(lines.dropFirst().map { $0.prefix { $0 != ":" }.lowercased() })
        check(answer.status == 200 && lines.first == "POST /v1/messages HTTP/1.1" && names.isSuperset(of: ["anthropic-version", "anthropic-beta", "content-type", "authorization", "x-api-key", "content-length"])
              && names.isSubset(of: ["host", "accept", "user-agent", "accept-encoding", "content-length", "connection", "content-type", "anthropic-version", "anthropic-beta", "authorization", "x-api-key"]), "The engine gets the head's known fields alone: \(lines)")
    }

    /// An answer comes in pieces as the engine writes them, and an engine whose chat has hung up is let go at once.
    private static func doorHangsUp() async throws {
        let listener = try BenchProxy.listen(), left = Mutex<Double?>(nil), clock = ContinuousClock()
        Thread.detachNewThread {
            let client = accept(listener.fd, nil, nil)
            var buffer: [UInt8] = []
            _ = Wire.head(client, &buffer, limit: 65536, patience: 5)
            _ = Wire.send(client, Array("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n6\r\ndata:1\r\n".utf8), within: 5)
            usleep(300_000)
            _ = Wire.send(client, Array("6\r\ndata:2\r\n".utf8), within: 5)
            let began = clock.now
            while Wire.receive(client, patience: 10) != nil {}
            left.withLock { $0 = BenchRunner.seconds(clock.now - began) }
            close(client)
            close(listener.fd)
        }
        let door = try opened(listener.port)
        defer { door.end() }
        guard let fd = Wire.connect("127.0.0.1", door.port, patience: 5) else { return check(false, "The door answers") }
        _ = Wire.send(fd, Array("POST /v1/messages HTTP/1.1\r\nx-api-key: \(door.token)\r\nContent-Length: 2\r\n\r\n{}".utf8), within: 5)
        var text = "", first: ContinuousClock.Instant?, second: ContinuousClock.Instant?
        while second == nil, let more = Wire.receive(fd, patience: 5) {
            text += String(decoding: more, as: UTF8.self)
            if first == nil, text.contains("data:1") { first = clock.now }
            if text.contains("data:2") { second = clock.now }
        }
        check(first != nil && second != nil && second! - first! > .milliseconds(150), "An answer's pieces come as the engine writes them")
        close(fd)
        check(await soon { left.withLock { $0 } != nil } && left.withLock { $0 ?? 9 } < 2, "Stop in the harness stops the engine: \(left.withLock { $0 ?? -1 }) s")
    }

    /// Block Internet switched while an answer comes, on or off: the answer comes to its end, and the next request goes by the new word.
    private static func doorSwitched() async throws {
        let search = #"{"tools":[{"type":"web_search_20250305"}]}"#
        for before in [true, false] {
            let listener = try BenchProxy.listen(), switched = Mutex(false), blocked = Mutex(before)
            Thread.detachNewThread {
                for turn in 0 ..< (before ? 2 : 1) {
                    let client = accept(listener.fd, nil, nil)
                    var buffer: [UInt8] = []
                    _ = Wire.head(client, &buffer, limit: 65536, patience: 5)
                    _ = Wire.send(client, Array("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n6\r\ndata:1\r\n".utf8), within: 5)
                    for _ in 0 ..< 250 where turn == 0 && !switched.withLock({ $0 }) { usleep(20_000) }
                    _ = Wire.send(client, Array("6\r\ndata:2\r\n0\r\n\r\n".utf8), within: 5)
                    close(client)
                }
                close(listener.fd)
            }
            let door = try opened(listener.port) { $0.blocked = { blocked.withLock { $0 } } }
            defer { door.end() }
            guard let fd = Wire.connect("127.0.0.1", door.port, patience: 5) else { return check(false, "The door answers") }
            _ = Wire.send(fd, Array("POST /v1/messages HTTP/1.1\r\nx-api-key: \(door.token)\r\nContent-Length: 2\r\n\r\n{}".utf8), within: 5)
            var text = ""
            while let more = Wire.receive(fd, patience: 8) {
                text += String(decoding: more, as: UTF8.self)
                if text.contains("data:1"), !switched.withLock({ $0 }) {
                    blocked.withLock { $0 = !before }
                    switched.withLock { $0 = true }
                }
            }
            close(fd)
            check(text.contains("data:1") && text.contains("data:2\r\n0\r\n"), "Block Internet switched \(before ? "off" : "on") in the middle of an answer lets it come to its end: \(text.suffix(60))")
            let next = await send(door, "/v1/messages", search)
            check(next.status == (before ? 200 : 400), "and the next request goes by the new word: \(next)")
        }
    }

    // MARK: Around a chat

    /// The sandbox as a chat has it: the engine is shut, whoever asks, and the door is not.
    private static func doorSandbox(_ root: URL) async throws {
        let engine = try StubServer(), other = try StubServer()
        defer { engine.stop(); other.stop() }
        for each in [engine, other] { each.answers.withLock { $0["GET /v1/models"] = (200, "ENGINE"); $0["POST /v1/web/fetch"] = (200, "ENGINE") } }
        let known = EngineDoor.ports.withLock { $0 }
        defer { EngineDoor.ports.withLock { $0 = known } }
        EngineDoor.ports.withLock { $0.formUnion([engine.port, other.port]) }
        let door = try opened(engine.port)
        defer { door.end() }
        let profile = try NetworkBlock.profile(sockets: [], shut: LocalServices.rules(LocalServices.shut(tool: "claude", home: root.path, own: [door.port], closed: true)))
        func curl(_ words: String...) async -> (status: Int32, text: String) {
            let result = await BenchProcess.run([NetworkBlock.sandbox, "-p", profile, "/usr/bin/curl", "-sS", "-m", "5"] + words, environment: ["PATH": "/usr/bin:/bin", "HOME": root.path], directory: root.path, patience: .seconds(20))
            return (result?.ending.status ?? -1, result?.output ?? "")
        }
        for host in ["127.0.0.1", "localhost", "[::1]"] {
            let direct = await curl("http://\(host):\(engine.port)/v1/web/fetch", "-d", "{}", "-H", "Authorization: Bearer the-engines-key"), beside = await curl("http://\(host):\(other.port)/v1/models")
            check(direct.status == 7 && beside.status == 7, "A program of the chat's reaches no engine by \(host), with its key or without: \(direct) \(beside)")
        }
        let model = await curl(door.address + "/v1/models", "-H", "Authorization: Bearer " + door.token), fetch = await curl(door.address + "/v1/web/fetch", "-d", "{}", "-H", "Authorization: Bearer " + door.token)
        check(model.text == "ENGINE" && fetch.text.contains("for the model's answers only") && engine.asked.withLock { $0 } == ["GET /v1/models | Authorization: Bearer the-engines-key"], "By the door it reaches the model and nothing else: \(fetch)")
        // One that starts later: the sandbox can't be told, the proxy is.
        let shut = NetworkWiring.ports(tool: "claude", home: root.path, own: [door.port]), late = 47_999
        let before = (shut(true)[late], shut(true)[engine.port])
        EngineDoor.ports.withLock { $0.formUnion([late, door.port]) }
        check(before == (nil, .engine) && shut(true)[late] == .engine && shut(false)[late] == nil && shut(true)[door.port] == nil, "An engine that is found later is shut to the chat's proxy from then on, and never the chat's own door")
        // With the app's own proxy, which is outside of the sandbox.
        check(LocalServices.shut(tool: "claude", home: root.path, closed: true)[engine.port] == .engine && LocalServices.shut(tool: "claude", home: root.path)[engine.port] == nil, "The chat's proxy has the same list, and a chat with the whole internet has the engines")
        let lines = try LocalServices.lines(tool: "claude", home: root.path).joined(separator: "\n")
        check(lines.contains(LocalSettings.location().file.path) && lines.contains(#"/\.omlx/settings\.json$"#), "oMLX's settings with its key are shut to it")
        let quiet = lines.split(separator: "\n").filter { $0.hasPrefix("(deny file-read-metadata (with no-report) ") }
        check(quiet.contains { $0.contains(LocalSettings.location().file.path) }, "and to ask whether they are there is no try to read them: \(quiet.count)")
    }

    private static func doorLaunch(_ root: URL) async throws {
        let script = root.appendingPathComponent("door.command"), project = root.appendingPathComponent("door-project"), store = Store(root.appendingPathComponent("door-store"))
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let stub = try StubServer(), secure = "https://127.0.0.1:\(stub.port)"
        defer { stub.stop() }
        let engine = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:\(stub.port)"), key: "the-endpoints-key", helper: "/nowhere", live: EndpointLive())
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", EngineDoor.variable: "http://127.0.0.1:1"]
        setup.door = { try EngineDoor.open($0, tool: $1, store: store, blocked: $2, why: $3) }
        func launch(_ switches: NetSwitches, _ engine: any Engine) throws -> (ChatLaunch, [String: String]) {
            let launch = try ChatLaunch.make(mode: .new, path: project.path, model: large, tool: "claude", engine: engine, switches: switches, setup: setup)
            return (launch, launch.values)
        }
        let (free, plain) = try launch(NetSwitches(), engine)
        check(free.door == nil && plain[EngineDoor.variable] == nil && plain[Recipe.keyVariable] == nil, "A chat with the whole internet asks the engine itself, as ever")
        for switches in [NetSwitches(blocked: true), NetSwitches(rules: NetRules(sites: ["video.example"]))] {
            let (made, values) = try launch(switches, engine), profile = values[NetworkBlock.profileVariable] ?? ""
            guard let door = made.door else { check(false, "A chat in the sandbox has a door"); continue }
            check(values[EngineDoor.variable] == door.address && values[Recipe.keyVariable] == door.token && !made.environment.contains { $0.contains("the-endpoints-key") || $0.contains(":\(stub.port)/") }, "A chat in the sandbox is told of its door alone, and never the engine's key")
            check(profile.contains("(deny network-outbound") && profile.contains("localhost:\(stub.port)\"") && !profile.contains("localhost:\(door.port)\""), "and the engine's own port is shut to it")
            let folder = door.folder
            check(folder.map { fm.fileExists(atPath: $0.path) } == true && made.without("PATH").door === door, "The door has its folder while the chat runs")
            door.leave()
            check(folder.map { fm.fileExists(atPath: $0.path) } == false, "and none after it")
        }
        // What holds a chat, as its door hears it. Codex kept to its folder has no internet there.
        func held(_ tool: String, _ switches: NetSwitches, _ fence: Fence.Word) throws -> [LocalServices.Why]? {
            let made = try ChatLaunch.make(mode: .new, path: project.path, model: large, tool: tool, engine: engine, switches: switches, fence: fence, setup: setup)
            defer { made.door?.leave() }
            return made.door.map { $0.setup.blocked() ? [.internet, $0.setup.why()] : [$0.setup.why()] }
        }
        let kept = Fence.Word.kept(Fence.Ask(project: project.path, chat: UUID().uuidString, nonce: "n", harness: "codex"))
        let whys = [try held("codex", NetSwitches(), kept), try held("codex", NetSwitches(blocked: true), kept), try held("claude", NetSwitches(rules: NetRules(sites: ["video.example"])), .unsaid), try held("claude", NetSwitches(rules: NetRules(lan: false)), .unsaid), try held("claude", NetSwitches(), .unsaid)]
        check(whys == [[.folder], [.internet, .folder], [.sites], [.network], nil], "The door knows what holds its chat: \(whys)")
        do {
            _ = try launch(NetSwitches(blocked: true), EndpointEngine(settings: EndpointSettings(url: secure), key: "", helper: "/nowhere", live: EndpointLive()))
            check(false, "An engine by https has no door")
        } catch { check(error.localizedDescription.contains("answers by https, so the chat was not started"), "A chat that can't have a door is not started, and says why: \(error.localizedDescription)") }
        setup.door = { _, _, _, _ in throw EngineDoor.Fault.shut }
        do { _ = try launch(NetSwitches(blocked: true), engine); check(false, "Without a door nothing starts") } catch { check(error.localizedDescription.contains("so the chat was not started"), "Nor one whose door doesn't open: never the direct way instead") }
        // What an earlier run of the app left.
        let old = store.dir.appendingPathComponent("doors/999999-4242"), mine = store.dir.appendingPathComponent("doors/\(getpid())-4243"), list = store.dir.appendingPathComponent(Recipe.files(at: "http://127.0.0.1:4242")[1])
        for folder in [old, mine] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data().write(to: list)
        EngineDoor.sweep(store)
        check(!fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: list.path) && fm.fileExists(atPath: mine.path), "What the doors of an app that ended left behind is cleared up")
        check(EngineDoor.serves("/Applications/Ollama.app/Contents/Resources/ollama", ["ollama", "serve"]) && EngineDoor.serves("/usr/bin/python3", ["python3", "-m", "mlx_lm.server"]) && !EngineDoor.serves("/usr/bin/python3", ["python3", "-m", "http.server"]), "A program that serves models is known by its name")
        check(EngineDoor.ports.withLock { $0 }.isSuperset(of: [11434, 1234]), "Ollama and LM Studio are shut at their usual ports before they run")
        check(NetworkBlock.unheld["openclaw"] != nil && NetworkBlock.unheld.count == 1
              && NetworkAnswer(NetSummary(), blocked: true, unheld: "OpenClaw").title == "This chat doesn’t start" && NetworkAnswer(NetSummary(), blocked: false, unheld: "OpenClaw").title.hasPrefix("Nothing")
              && NetworkWords.block(on: false, wait: nil, place: nil, allowed: 0, harness: "openclaw").hasPrefix("Can’t help here") && NetworkHub.gap(of: "openclaw")?.contains("Block Internet") == false, "OpenClaw, whose gateway asks the engine itself, isn't offered Block Internet as if it held")
    }

    /// Hermes Agent keeps the address and the key with a conversation: its chats have one door, which is the same again after a quit.
    private static func doorHermes(_ root: URL) async throws {
        let stub = try StubServer(), store = Store(root.appendingPathComponent("door-hermes")), home = root.appendingPathComponent("door-hermes-home")
        defer { stub.stop(); EngineDoor.forget() }
        EngineDoor.forget()
        let engine = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:\(stub.port)"), key: "", helper: "/nowhere", live: EndpointLive())
        guard let first = try EngineDoor.open(engine, tool: "hermes", store: store, blocked: { false }), let second = try EngineDoor.open(engine, tool: "hermes", store: store, blocked: { true }),
              let other = try EngineDoor.open(engine, tool: "pi", store: store, blocked: { true }) else { return check(false, "Hermes Agent's chats have a door") }
        check(first === second && other !== first && first.setup.blocked(), "Hermes Agent's chats share one door, which holds for all of them")
        first.leave()
        let (port, token) = (first.port, first.token)
        let there = await send(first, "/", method: "HEAD")
        check(there.status == 200, "It stays as a chat ends")
        EngineDoor.forget()
        let again = try EngineDoor.open(engine, tool: "hermes", store: store, blocked: { true })
        check(again?.port == port && again?.token == token && again !== first, "and is the same after a quit, port and key")
        let mode = (try? fm.attributesOfItem(atPath: store.dir.appendingPathComponent("hermes-door").path)[.posixPermissions]) as? Int
        check(mode == 0o600, "which the account alone can read")
        other.leave()
        // One that fell is not given to the next chat.
        again?.breakDown()
        let fell = await soon { again?.stands == false }
        try? await Task.sleep(for: .milliseconds(300))
        let next = try EngineDoor.open(engine, tool: "hermes", store: store, blocked: { true })
        again?.end()
        let up = next == nil ? (status: 0, text: "") : await send(next!, "/", method: "HEAD")
        check(fell && next !== again && next?.port == port && next?.token == token && up.status == 200 && next?.folder.map { fm.fileExists(atPath: $0.path) } == true,
              "After one that fell the next chat gets a new one, with the same port and key and a folder of its own: \(fell) \(String(describing: next?.port)) \(port) \(up)")
        // A conversation goes on only where it began.
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let database = HermesStore.database(home: home.path), id = "local-0123456789abcdef", old = "local-fedcba9876543210"
        let made = await BenchProcess.run(["/usr/bin/sqlite3", database.path, "CREATE TABLE sessions (id TEXT PRIMARY KEY, billing_base_url TEXT); INSERT INTO sessions VALUES ('\(id)', 'http://127.0.0.1:\(port)/v1'), ('\(old)', 'http://127.0.0.1:8000/v1'), ('local-0000000000000000', NULL);"],
                                          environment: [:], directory: home.path, patience: .seconds(20))
        check(made?.ending.status == 0, "The checks have a database of Hermes Agent's")
        func says(_ id: String, _ blocked: Bool) -> String? { EngineDoor.crosses(HermesStore.engine(of: id, at: database), blocked: blocked, store: store) }
        check(says(id, true) == nil && says(old, false) == nil && says("local-0000000000000000", true) == nil && says("local-0000000000000000", false) == nil, "A conversation goes on as it began, and one without a turn either way")
        let shut = says(old, true) ?? "", open = says(id, false) ?? ""
        check(shut.hasSuffix("can't be reached with Block Internet on. Start a new chat for it.") && open.hasSuffix("is there only with Block Internet on. Start a new chat, or switch Block Internet on here to go on."), "The other way it says why not, and what to do: \(shut) \(open)")
        // A conversation that 1.0.3 kept off the internet has the engine's own address as well: there were no doors yet.
        check(!["without Block Internet", "Internet off"].contains { shut.contains($0) }, "It says nothing of how a conversation from before 1.0.4 began, and has nobody take the block off: \(shut)")
        // Another program has the port as the app starts again: the next door gets another, and what began at the first is known for what it is.
        EngineDoor.forget()
        guard let stranger = listens(port) else { return check(false, "The checks take the door's port") }
        let taken = says(id, true)
        var one = try EngineDoor.open(engine, tool: "hermes", store: store, blocked: { true }), two = try EngineDoor.open(engine, tool: "hermes", store: store, blocked: { true })
        close(stranger)
        check(taken?.contains("had with Block Internet is gone. Start a new chat") == true, "A blocked conversation isn't sent to whoever has its door's port now: \(taken ?? "it is")")
        check(one != nil && one === two && one?.port != port && [true, false].allSatisfy { says(id, $0) == taken } && says(old, false) == nil && says(old, true) == shut,
              "Later it isn't said to have begun without Block Internet, nor let start where nobody answers: \(says(id, true) ?? "nothing") \(says(id, false) ?? "nothing")")
        // The engine moves while two chats are open: their door is theirs until the last of them has gone.
        let moved = try StubServer()
        defer { moved.stop() }
        let next2 = try EngineDoor.open(EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:\(moved.port)"), key: "", helper: "/nowhere", live: EndpointLive()), tool: "hermes", store: store, blocked: { true })
        weak let shared = one
        check(next2 != nil && next2 !== one, "The next chat has a door to where the engine is now")
        one?.leave()
        one = nil
        let still = two == nil ? 0 : await send(two!, "/", method: "HEAD").status
        two?.leave()
        two = nil
        check(await soon { shared == nil } && still == 200, "A chat that ends doesn't shut the door of the other, and the last one does: \(still)")
    }

    /// A listener of another program's at a port. Nil when somebody has it.
    private static func listens(_ port: Int) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var on: Int32 = 1, address = sockaddr_in()
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0, listen(fd, 4) == 0 else { close(fd); return nil }
        return fd
    }

    /// Every harness is started at the door by the app's own launcher, on oMLX too, and nothing of it is written into the harness's own files.
    private static func doorRecipes(_ root: URL) async throws {
        let dir = root.appendingPathComponent("door-recipes"), bin = dir.appendingPathComponent("bin"), folder = dir.appendingPathComponent("doors/1-2"), store = Store(dir)
        for each in [bin, folder] { try fm.createDirectory(at: each, withIntermediateDirectories: true) }
        let tools = ["claude", "codex", "opencode", "pi", "omp", "vibe", "copilot", "qwen", "goose", "hermes"]
        for name in tools {
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: bin.appendingPathComponent(name))
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.appendingPathComponent(name).path)
        }
        let stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock {
            $0["GET /health"] = (200, #"{"status":"healthy"}"#)
            $0["GET /v1/models/status"] = (200, #"{"models":[{"id":"big","loaded":true,"max_context_window":131072,"model_type":"llm"}]}"#)
        }
        let door = "http://127.0.0.1:\(stub.port)"
        try Data(#"{"version":"1.0","server":{"host":"127.0.0.1","port":\#(stub.port)},"auth":{"api_key":"the-chats-key"},"claude_code":{"haiku_model":"small-one"}}"#.utf8).write(to: folder.appendingPathComponent(EngineDoor.settings))
        for tool in tools {
            let step = await EngineRun.step(["launch", tool, "--model", "big"], engine: OMLXEngine(cli: "/nowhere"), store: store,
                                            environment: ["PATH": bin.path + ":/usr/bin:/bin", "HOME": dir.path, EngineDoor.variable: door, EngineDoor.knownVariable: "http://127.0.0.1:8000", EngineDoor.folderVariable: folder.path, Recipe.keyVariable: "the-chats-key"], here: dir.path)
            guard case .become(let program, let words, let values) = step else { check(false, "\(tool) starts at the door: \(step)"); continue }
            var all = words.joined(separator: "\n") + values.filter { $0.key != "PATH" }.map { $0.key + "=" + $0.value }.joined(separator: "\n")
            for file in values.values.filter({ $0.hasPrefix(dir.path) && $0.hasSuffix(".json") }) + [folder.appendingPathComponent("config.yaml").path] { all += (try? String(contentsOfFile: file, encoding: .utf8)) ?? "" }
            check(program == bin.appendingPathComponent(tool).path && all.contains(door) && all.contains("the-chats-key") && values[EngineDoor.variable] == nil && values[EngineDoor.folderVariable] == nil, "\(tool) is started on oMLX at the chat's own door, with the chat's own key")
            if tool == "claude" { check(values["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == "small-one" && values["ANTHROPIC_DEFAULT_OPUS_MODEL"] == "big", "with the models that oMLX has for Claude Code's tiers") }
            if tool == "opencode" { check(words.contains("omlx/big") && values[BrowserWiring.opencodeVariable]?.contains(#""omlx":{"npm""#) == true, "OpenCode under the name that a conversation from an open chat has: \(words)") }
            // As oMLX's own launcher has it for http://127.0.0.1:8000/v1 and "big", by Python's hashlib.
            if tool == "vibe" { check(values["VIBE_ACTIVE_MODEL"] == "omlx-a62372288b54d1aa" && values["VIBE_MODELS"]?.contains(#""alias":"omlx-a62372288b54d1aa""#) == true && values[EngineDoor.knownVariable] == nil, "and Vibe's model by the name that it keeps with a conversation from an open chat: \(values["VIBE_ACTIVE_MODEL"] ?? "none")") }
            if tool == "codex" { check(words.contains("model_provider=\"omlx\""), "and Codex under the name its conversations have") }
        }
        check(try fm.contentsOfDirectory(atPath: dir.path).allSatisfy { !$0.hasPrefix(".") }, "Nothing is written into a harness's own files")
        check(Recipe.vibeOMLX("http://127.0.0.1:8000/v1", "org/Größe \"q\"\\8 \u{1F600}") == "omlx-790bbda472213ba8", "also for a model with other letters: \(Recipe.vibeOMLX("http://127.0.0.1:8000/v1", "org/Größe \"q\"\\8 \u{1F600}"))")
        // On an endpoint the app's own recipe starts both: the same model has one name, at each door and without one.
        func named(_ target: Recipe.Target) throws -> String? { try Recipe.vibe(EngineRun.Launch(tool: "vibe", model: "big", options: [], words: []), target: target, context: nil, environment: [:]).environment["VIBE_ACTIVE_MODEL"] }
        let free = try named(Recipe.Target(base: "http://127.0.0.1:9000", name: "Mine")), doors = try [1, 2].map { try named(Recipe.Target(base: "http://127.0.0.1:\($0)", name: "Mine", known: "http://127.0.0.1:9000")) }
        check(free?.hasPrefix("shellstar-") == true && doors == [free, free], "A Vibe conversation keeps its model through Block Internet and a new start: \(free ?? "none") \(doors)")
        let lost = await EngineRun.step(["launch", "claude", "--model", "big"], engine: OMLXEngine(cli: "/nowhere"), store: store, environment: ["PATH": bin.path, "HOME": dir.path, EngineDoor.variable: door, EngineDoor.folderVariable: "/nowhere"], here: dir.path)
        if case .say(_, 1) = lost {} else { check(false, "A door without its settings starts nothing: \(lost)") }
        let silent = try BenchProxy.freePort(), started = await EngineRun.step(["start"], engine: OllamaEngine(base: URL(string: "http://127.0.0.1:\(silent)")!, helper: "/nowhere", folder: dir), store: store,
                                                                    environment: ["PATH": bin.path, "HOME": dir.path, "SHELLSTAR_OLLAMA": "/nowhere", EngineDoor.variable: door, EngineDoor.folderVariable: folder.path], here: dir.path)
        check(started == .say("Ollama is not installed.", 1), "A server that is off is started, and not taken for one that runs because the door answers: \(started)")
        check(EngineRun.refusal("hermes", on: OllamaEngine(base: URL(string: door)!, helper: "/nowhere", folder: dir)) != nil && EngineRun.refusal("claude", on: OMLXEngine(cli: "/nowhere")) != nil, "Without a door each is started as ever")
    }

    /// The browser beside such a chat is in the app, outside of the sandbox.
    private static func doorWall() async throws {
        let known = EngineDoor.ports.withLock { $0 }
        defer { EngineDoor.ports.withLock { $0 = known } }
        EngineDoor.ports.withLock { $0 = [8123] }
        for text in ["http://127.0.0.1:8123/admin", "http://localhost:8123/", "http://[::1]:8123/x", "ws://a.localhost:8123/"] {
            let url = URL(string: text)!
            check(EngineDoor.serves(url) && BrowserWall.bar(url, ["video.example"]) == .engine && BrowserWall.bar(url, []) == nil, "The browser beside a chat in the sandbox doesn't open the engine: \(text)")
        }
        check(!EngineDoor.serves(URL(string: "http://127.0.0.1:3000/")!) && !EngineDoor.serves(URL(string: "http://example.com:8123/")!), "A dev server and another computer are as they were")
        for rules in [BrowserWall.rules(near: false, engines: [8123]), BrowserWall.rules(["video.example"], engines: [8123])] {
            check(rules.contains(#"^[a-z]+://localhost:8123/"},"action":{"type":"block"}"#) && (try? JSONSerialization.jsonObject(with: Data(rules.utf8))) != nil, "WebKit's rules say so too")
            let folder = fm.temporaryDirectory.appendingPathComponent("door-rules-\(UUID().uuidString)")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: folder) }
            let made = try? await WKContentRuleListStore(url: folder)?.compileContentRuleList(forIdentifier: "door", encodedContentRuleList: rules)
            check(made != nil, "and WebKit takes them")
        }
    }
}
