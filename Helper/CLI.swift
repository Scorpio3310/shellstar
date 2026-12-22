import Foundation

/// `shellstar-browser <command> [words…] [--name value…]`: one request, its reply on standard output, a failure on
/// standard error. Exit status 0 when done, 1 when it failed, 2 when the command line could not be read.
enum CLI {
    struct Usage: Error {
        let words: String
        /// The command the words are about, for the usage line after them.
        var tool: BrowserTool? = nil
    }

    /// What the words on the command line ask for.
    enum Plan: Equatable {
        case help(BrowserCommand?)
        case version
        case mcp(socket: String?, brief: Bool = false)
        /// A page a program in the chat opens as it would open a web browser.
        case browser(String, socket: String?)
        /// `said`: how words were taken that are not this command's own, for the reply's first lines.
        case request(BrowserCommand, BrowserArguments, socket: String?, json: Bool, said: [String] = [])
    }

    /// Words whose parameter takes what is left of the command line, spaces and all: `type hello world`.
    static let rest: Set<String> = ["text", "name", "value", "expression"]

    static func parse(_ words: [String]) throws(Usage) -> Plan {
        var socket: String?, browser: String?
        var json = false, mcp = false, help = false, version = false, brief = false
        var command: String?
        var positional: [String] = []
        var options: [JSONValue.Member] = [], said: [String] = []
        var literal = false
        var index = 0
        func value(for name: String, inline: String?) throws(Usage) -> String {
            if let inline { return inline }
            index += 1
            guard index < words.count else { throw Usage(words: "--\(name) needs a value.", tool: command.flatMap(BrowserTool.named)) }
            return words[index]
        }
        while index < words.count {
            let word = words[index]
            defer { index += 1 }
            if literal || !(word.hasPrefix("--") && word.count > 2) && word != "-h" {
                if word == "--" && !literal { literal = true; continue }
                if command == nil { command = word } else { positional.append(word) }
                continue
            }
            if word == "-h" { help = true; continue }
            var name = String(word.dropFirst(2))
            var inline: String?
            if let equals = name.firstIndex(of: "=") {
                inline = String(name[name.index(after: equals)...])
                name = String(name[..<equals])
            }
            switch name {
            case "socket": socket = try value(for: name, inline: inline)
            case "browser":
                guard browser == nil else { throw Usage(words: "--browser is given twice.") }
                browser = try value(for: name, inline: inline)
            case "tools" where command == nil:
                let list = try value(for: name, inline: inline)
                guard ["short", "all"].contains(list) else { throw Usage(words: "--tools is short or all.") }
                brief = list == "short"
            case "json", "mcp", "help", "version":
                guard inline == nil else { throw Usage(words: "--\(name) takes no value.") }
                switch name {
                case "json": json = true
                case "mcp": mcp = true
                case "help": help = true
                default: version = true
                }
            default:
                guard let tool = command.flatMap(BrowserTool.near) else {
                    if command == nil { throw Usage(words: "--\(name) is not an option of shellstar-browser. Options of a command go after the command.") }
                    continue
                }
                if tool.parameter(name) == nil, let meant = tool.meant(name) {
                    said.append("Took --\(name) as --\(meant.name).")
                    name = meant.name
                }
                guard let parameter = tool.parameter(name) else {
                    let known = tool.parameters.map { "--" + $0.name }.joined(separator: ", ")
                    throw Usage(words: known.isEmpty ? "\(tool.command.rawValue) takes no options."
                                    : "\(tool.command.rawValue) has no option --\(name). Its options: \(known).", tool: tool)
                }
                let given: String
                if parameter.type == "boolean" {
                    if let inline {
                        given = inline
                    } else if index + 1 < words.count, ["true", "false"].contains(words[index + 1].lowercased()) {
                        index += 1
                        given = words[index]
                    } else {
                        given = "true"
                    }
                } else {
                    given = try value(for: name, inline: inline)
                }
                guard !options.contains(where: { $0.key == name }) else { throw Usage(words: "--\(name) is given twice.", tool: tool) }
                options.append(.init(key: name, value: .string(given)))
            }
        }
        if version { return .version }
        if help && command == nil { return .help(nil) }
        if let browser {
            guard command == nil, !mcp, !json else { throw Usage(words: "--browser takes a URL and no command, --mcp or --json.") }
            // A word that starts with "-" would be an option to the browser it goes on to, not a page.
            guard !browser.isEmpty, !browser.hasPrefix("-") else { throw Usage(words: "--browser needs a URL, such as http://localhost:5173/.") }
            return .browser(browser, socket: socket)
        }
        if mcp {
            guard command == nil, !json else { throw Usage(words: "--mcp takes no command: the MCP client sends them.") }
            return .mcp(socket: socket, brief: brief)
        }
        guard let command else {
            if help { return .help(nil) }
            throw Usage(words: "Name a command.")
        }
        if command == "help" {
            guard let topic = positional.first else { return .help(nil) }
            guard positional.count == 1, let tool = BrowserTool.named(topic) else {
                throw Usage(words: "There is no command \"\(positional.joined(separator: " "))\".")
            }
            return .help(tool.command)
        }
        guard let tool = BrowserTool.near(command) else {
            throw Usage(words: "There is no command \"\(command)\".")
        }
        if BrowserTool.named(command) == nil { said.insert("\(command) is \(tool.command.rawValue) here.", at: 0) }
        if help { return .help(tool.command) }
        // Words fill the positions the options left open, in the table's order.
        let open = positions(tool, positional).filter { name in !options.contains { $0.key == name } }
        var words = positional
        if words.count > open.count {
            guard let last = open.last, rest.contains(last) else {
                let named = open.isEmpty ? "no words" : open.count == 1 ? "1 word (\(open[0]))" : "\(open.count) words (\(open.joined(separator: ", ")))"
                throw Usage(words: "\(tool.command.rawValue) takes \(named), not \(words.count). Put text with spaces in quotes.", tool: tool)
            }
            let tail = words[(open.count - 1)...].joined(separator: " ")
            words = Array(words.prefix(open.count - 1)) + [tail]
        }
        for (name, word) in zip(open, words) {
            options.append(.init(key: name, value: .string(word)))
        }
        do {
            return .request(tool.command, try tool.arguments(options), socket: socket, json: json, said: said)
        } catch {
            throw Usage(words: explain(error, tool), tool: tool)
        }
    }

    /// The parameters the words go to: the table's, but `tabs select t2` and `tabs close t2` name a tab, where
    /// `tabs new <url>` gives an address.
    static func positions(_ tool: BrowserTool, _ words: [String]) -> [String] {
        guard tool.command == .tabs, let action = words.first?.lowercased(), ["select", "close"].contains(action) else { return tool.positional }
        return ["action", "tab"]
    }

    static func explain(_ problem: ArgumentProblem, _ tool: BrowserTool) -> String {
        let command = tool.command.rawValue
        switch problem {
        case .unknown(let key): return "\(command) has no option --\(key)."
        case .missing(let key):
            let place = tool.positional.contains(key) ? "<\(key)>" : "--\(key)"
            return "\(command) needs \(place)" + (tool.parameter(key).map { ": \($0.summary)." } ?? ".")
        case .wrongType(let key):
            return "--\(key) must be " + (tool.parameter(key).map { BrowserTool.kind($0.type) } ?? "something else") + "."
        }
    }

    /// Runs what the command line asks for and gives the exit status.
    static func run(_ words: [String], environment: [String: String]) -> Int32 {
        // Nothing to do: the help, where a person who typed the bare name looks for it, and the status of a usage error.
        guard !words.isEmpty else {
            standardError(help(nil))
            return 2
        }
        let plan: Plan
        do {
            plan = try parse(words)
        } catch {
            var text = "shellstar-browser: \(error.words)\n"
            if let tool = error.tool {
                text += "Usage: shellstar-browser \(tool.usage)\n"
            } else {
                text += "Run shellstar-browser help to see the commands.\n"
            }
            standardError(text)
            return 2
        }
        let directory = FileManager.default.currentDirectoryPath
        switch plan {
        case .help(let command):
            standardOutput(help(command))
            return 0
        case .version:
            standardOutput("\(HelperInfo.name) \(HelperInfo.version) (protocol \(BrowserWire.version))\n")
            return 0
        case .browser(let address, let socket):
            let link = BrowserLink(socket: BrowserLink.socketPath(option: socket, environment: environment, directory: directory), environment: environment)
            return Opener.run(address, link: link, environment: environment)
        case .mcp(let socket, let brief):
            MCPServer(link: BrowserLink(socket: BrowserLink.socketPath(option: socket, environment: environment, directory: directory), environment: environment), brief: brief).run()
        case .request(let command, let arguments, let socket, let json, let said):
            let link = BrowserLink(socket: BrowserLink.socketPath(option: socket, environment: environment, directory: directory), environment: environment)
            let request = BrowserRequest(id: 1, command: command, arguments: arguments, client: HelperInfo.name)
            return finish(link.send(request).map { $0.saying(said) }, json: json)
        }
    }

    /// Prints the reply. A screenshot's file stays where the app wrote it: its path is the last line.
    static func finish(_ outcome: Result<BrowserReply, LinkFailure>, json: Bool) -> Int32 {
        let reply: BrowserReply
        switch outcome {
        case .success(let answer):
            reply = answer
        case .failure(let failure):
            if let detail = failure.detail { standardError("shellstar-browser: \(detail)\n") }
            reply = .failure(1, .failed, failure.text)
        }
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
            let data = (try? encoder.encode(reply)) ?? Data()
            standardOutput(String(decoding: data, as: UTF8.self) + "\n")
        } else if reply.ok {
            var lines = reply.text.isEmpty ? [] : [reply.text]
            if let image = reply.image { lines.append(image) }
            standardOutput(lines.isEmpty ? "" : lines.joined(separator: "\n") + (lines.last!.hasSuffix("\n") ? "" : "\n"))
        } else {
            standardError(reply.text + (reply.text.hasSuffix("\n") ? "" : "\n"))
        }
        return reply.ok ? 0 : 1
    }

    /// The help text, from the same table as the MCP tools.
    static func help(_ command: BrowserCommand?) -> String {
        if let command, let tool = BrowserTool.all.first(where: { $0.command == command }) {
            var text = "Usage: shellstar-browser \(tool.usage)\n\n\(tool.summary)\n"
            if !tool.parameters.isEmpty {
                let rows = tool.parameters.map { parameter -> (String, String) in
                    let option = parameter.type == "boolean" ? "--\(parameter.name)" : "--\(parameter.name) \(BrowserTool.placeholder(parameter))"
                    var notes: [String] = []
                    if parameter.required { notes.append("required") }
                    if let place = tool.positional.firstIndex(of: parameter.name) {
                        notes.append("or the " + ["first", "second", "third", "fourth"][min(place, 3)] + " word")
                    }
                    return (option, parameter.summary + (notes.isEmpty ? "" : " (" + notes.joined(separator: ", ") + ")"))
                }
                let width = rows.map(\.0.count).max() ?? 0
                text += "\nOptions:\n" + rows.map { "  " + $0.0.padding(toLength: width + 3, withPad: " ", startingAt: 0) + $0.1 + "\n" }.joined()
            }
            text += "\nThe MCP tool: \(tool.command.toolName).\n"
            return text
        }
        var text = """
        shellstar-browser \(HelperInfo.version): the browser pane beside a chat in Shellstar, for the chat's agent.

        Usage:
          shellstar-browser <command> [words…] [--option value…] [--json] [--socket <path>]
          shellstar-browser help [<command>]
          shellstar-browser --mcp [--socket <path>] [--tools short]
              A stdio MCP server with the same commands as tools named browser_<command>.
              --tools short lists the ones most tasks need. The others go on working.
          shellstar-browser --browser <url> [--socket <path>]
              Opens a page on this Mac beside the chat, for programs that open a web browser ($BROWSER).
              Any other page goes to $\(Opener.fallbackVariable), else to open.

        Commands:

        """
        for tool in BrowserTool.all {
            text += "  \(tool.usage)\n      \(tool.summary)\n"
        }
        text += """

        Options:
          --json            Print the reply as JSON.
          --socket <path>   Shellstar's socket. Without it: $\(BrowserWire.socketVariable), else \(BrowserWire.socketName) in Shellstar's settings folder.
          --version         Print the version.

        Refs such as e12 come from the latest snapshot or find, and t2:e5 from tab t2. Every page command takes
        --tab <tab> to read or act in another tab. Put text with spaces in quotes.
        Exit status: 0 done, 1 it did not work (why is on standard error), 2 the command could not be read.

        """
        return text
    }

    // A reader that has gone, as `shellstar-browser help | head -1` leaves it, is no reason to crash.
    static func standardOutput(_ text: String) {
        try? FileHandle.standardOutput.write(contentsOf: Data(text.utf8))
    }
    static func standardError(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data(text.utf8))
    }
}
