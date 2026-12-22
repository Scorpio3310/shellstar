import Foundation

extension Tests {
    /// The limit of a reply that OpenCode gets on oMLX, in the configuration it is given inline.
    static func openCodeLimit(_ temp: URL) throws {
        typealias Window = OpenCodeLimit.Window
        check(OpenCodeLimit.reply(Window(context: 40960, output: 32768)) == 10240 && OpenCodeLimit.reply(Window(context: 40960)) == 10240
              && OpenCodeLimit.reply(Window(context: 98304, output: 32768)) == 24576
              && OpenCodeLimit.reply(Window(context: 131072, output: 32768)) == nil && OpenCodeLimit.reply(Window(context: 262144, output: 131072)) == nil
              && OpenCodeLimit.reply(Window(context: 40960, output: 8192)) == nil && OpenCodeLimit.reply(Window(context: 0)) == nil,
              "OpenCode on oMLX may write a quarter of a small window; from 128K up, and where oMLX says less, nothing changes")
        let small = Window(context: 40960, output: 32768), room = #","compaction":{"reserved":10240}"#
        let wanted = #""provider":{"omlx":{"models":{"Q-4bit":{"limit":{"context":40960,"output":10240}}}}}"# + room
        func content(_ existing: String?, _ project: [String] = []) -> String? {
            OpenCodeLimit.content(model: "Q-4bit", window: small, existing: existing, project: project)
        }
        check(content(nil) == "{" + wanted + "}" && content("  ") == "{" + wanted + "}"
              && content(#"{"permission":{"bash":"ask","*":"allow"},"plugin":["/a.js"],}"#) == #"{"permission":{"bash":"ask","*":"allow"},"plugin":["/a.js"],"# + wanted + "}"
              && content(#"{"provider":{"mine":{"name":"M"},"omlx":{"models":{"Q-4bit":{"name":"Q"},"B":{}}}},"model":"x"}"#)
                == #"{"provider":{"mine":{"name":"M"},"omlx":{"models":{"Q-4bit":{"name":"Q","limit":{"context":40960,"output":10240}},"B":{}}}},"model":"x""# + room + "}",
              "It goes beside what is there, the hooks' plugin, the rules in their order and other providers, under the names oMLX writes")
        let own = #"{"provider":{"omlx":{"models":{"Q-4bit":{"limit":{"context":40960,"output":2000}}}}}} // mine"#
        check(content(own) == nil && content(nil, [own]) == nil && content(nil, ["not json", #"{"provider":{"omlx":{"models":{"B":{"limit":{}}}}}}"#]) != nil
              && content("not json") == nil && content(#"{"provider":["a"]}"#) == nil,
              "A limit of the person's own for the model stays, inline or in the project's file, and what does not read is left as it is")
        // The room for a reply, by which OpenCode 2 sums up: the person's own stays, by either name and wherever it stands.
        func reserved(_ existing: String, _ file: String? = nil) -> String? {
            guard case .object(var config)? = OpenCodeRules.parse(existing) else { return nil }
            OpenCodeLimit.reserve(9000, in: &config, files: [file.flatMap(OpenCodeRules.parse)].compactMap { $0 })
            return OrderedJSON.object(config).text
        }
        check(reserved("{}") == #"{"compaction":{"reserved":9000}}"# && reserved(#"{"compaction":{"auto":false}}"#, #"{"compaction":{"prune":true}}"#) == #"{"compaction":{"auto":false,"reserved":9000}}"#
              && [#"{"compaction":{"reserved":5}}"#, #"{"compaction":{"buffer":"20%"}}"#, #"{"compaction":"off"}"#].allSatisfy { reserved($0) == $0 && reserved("{}", $0) == "{}" },
              "The room OpenCode 2 keeps for a reply is added beside other settings of the kind, and never over the person's own")
        // oMLX's list tells it, and a chat's start puts it in: for OpenCode on oMLX alone.
        let list = #"{"models":[{"id":"Q-4bit","model_alias":"q","model_type":"llm","max_context_window":40960,"max_tokens":32768,"loaded":true},"#
            + #"{"id":"Big","model_type":"llm","max_context_window":262144,"max_tokens":32768}]}"#
        _ = try Catalog.parse(Data(list.utf8), tool: "opencode", settings: LocalSettings(), defaultID: "")
        check(OpenCodeLimit.window(of: "Q-4bit") == small && OpenCodeLimit.window(of: "q") == small && OpenCodeLimit.window(of: "Big")?.context == 262144
              && OpenCodeLimit.window(of: "C") == nil, "Each model's window is known by its name and its alias once oMLX's list was read")
        let folder = temp.appendingPathComponent("opencode-limit")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("script")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        (setup.browser, setup.hooks, setup.network, setup.kept) = ({ nil }, { nil }, { nil }, { _ in false })
        setup.instructions = { _, _, _ in [:] }
        setup.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin"]
        func inline(_ tool: String, _ model: String, _ engine: any Engine, terminal: Bool = false) throws -> String? {
            try ChatLaunch.make(mode: .new, path: folder.path, model: model, tool: tool, engine: engine, fence: .off, terminal: terminal, setup: setup)
                .values[BrowserWiring.opencodeVariable]
        }
        let omlx = OMLXEngine(cli: "/nowhere/omlx-cli"), ollama = OllamaEngine(base: URL(string: "http://127.0.0.1:11434")!, helper: "/h", folder: folder)
        let started = [try inline("opencode", "Q-4bit", omlx), try inline("opencode", "Q-4bit", omlx, terminal: true)]
        check(started == ["{" + wanted + "}", "{" + wanted + "}"], "A chat of OpenCode's on oMLX starts with it, in the Chat view and in its terminal")
        let others = [try inline("opencode", "Big", omlx), try inline("pi", "Q-4bit", omlx), try inline("opencode", "Q-4bit", ollama)]
        check(others == [#"{"compaction":{"reserved":32000}}"#, nil, nil], "On a large window only the room for a reply, and nothing for another harness or on another engine: \(others)")
        try Data(own.utf8).write(to: folder.appendingPathComponent("opencode.jsonc"))
        let theirs = try inline("opencode", "Q-4bit", omlx)
        check(theirs == nil, "Nor in a project whose own file names the model's limit")
        OpenCodeLimit.note([:])
    }
}
