import Foundation
import Synchronization

// The helper's checks run build/shellstar-browser, as Tests/browser.sh builds it, against a stand-in for the app's
// end of the socket that the checks start themselves. Nothing here can reach a real Shellstar: every run of the
// helper gets a HOME of its own and is told a socket in a folder of these checks.

/// What the stand-in for the app does with a request.
fileprivate enum HelperAnswer: Sendable {
    case reply(BrowserReply)
    /// A line as it is, which need not be a reply at all.
    case raw(String)
    /// The connection ends without a reply.
    case hangUp
    /// The reply after a while, unless the helper stops waiting first.
    case later(Double, BrowserReply)
}

/// The app's end of the socket, as far as the helper can tell: a line of JSON in, a line of JSON out.
fileprivate final class HelperFakeApp: Sendable {
    let path: String
    let requests = Mutex<[BrowserRequest]>([])
    let lines = Mutex<[String]>([])
    /// Connections the helper closed while a reply was still to come: a cancelled call.
    let abandoned = Mutex(0)
    private let script: Mutex<@Sendable (BrowserRequest) -> HelperAnswer>
    private let listener: Int32
    private let stopped = Mutex(false)

    init(path: String) throws {
        self.path = path
        script = Mutex({ .reply(.success($0.id, "did \($0.command.rawValue)")) })
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard descriptor >= 0, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(descriptor, 16) == 0 else {
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        listener = descriptor
        Thread.detachNewThread { [self] in accept() }
    }

    func respond(_ answer: @escaping @Sendable (BrowserRequest) -> HelperAnswer) {
        script.withLock { $0 = answer }
    }
    var count: Int { requests.withLock { $0.count } }
    var last: BrowserRequest? { requests.withLock { $0.last } }
    /// Stops taking connections and removes the socket file at once, so that another stand-in can take the path.
    func stop() {
        stopped.withLock { $0 = true }
        unlink(path)
    }

    private func accept() {
        while !stopped.withLock({ $0 }) {
            var poller = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 50) > 0 else { continue }
            let connection = Darwin.accept(listener, nil, nil)
            guard connection >= 0 else { continue }
            Thread.detachNewThread { [self] in serve(connection) }
        }
        close(listener)
    }

    private func serve(_ connection: Int32) {
        defer { close(connection) }
        var on: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(connection, &chunk, chunk.count)
            guard count > 0 else { return }
            buffer += chunk[0..<count]
            while let end = buffer.firstIndex(of: 0x0A) {
                let line = Array(buffer[..<end])
                buffer.removeSubrange(...end)
                lines.withLock { $0.append(String(decoding: line, as: UTF8.self)) }
                guard let request = try? JSONDecoder().decode(BrowserRequest.self, from: Data(line)) else { return }
                requests.withLock { $0.append(request) }
                var reply: BrowserReply
                switch script.withLock({ $0 })(request) {
                case .reply(let answer): reply = answer
                case .raw(let words):
                    send(words + "\n", connection)
                    continue
                case .hangUp: return
                case .later(let seconds, let answer):
                    let end = Date().addingTimeInterval(seconds)
                    while Date() < end {
                        var poller = pollfd(fd: connection, events: Int16(POLLIN), revents: 0)
                        var byte: UInt8 = 0
                        if poll(&poller, 1, 20) > 0 && recv(connection, &byte, 1, MSG_PEEK) == 0 {
                            abandoned.withLock { $0 += 1 }
                            return
                        }
                    }
                    reply = answer
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = .withoutEscapingSlashes
                reply.id = reply.id == 0 ? request.id : reply.id
                send(String(decoding: (try? encoder.encode(reply)) ?? Data(), as: UTF8.self) + "\n", connection)
            }
        }
    }

    private func send(_ text: String, _ connection: Int32) {
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { write(connection, $0.baseAddress!, $0.count) }
            guard written > 0 else { return }
            offset += written
        }
    }
}

/// One run of `shellstar-browser --mcp`: lines in on standard input, every line of standard output kept.
fileprivate final class HelperSession {
    let process = Process()
    let output = Shared<[String]>([])
    let errors = Shared("")
    /// Standard output has ended.
    let ended = Shared(false)
    private let input: Int32

    /// `nonblocking`: the helper's standard input and output do not block, as some clients hand them over.
    init(_ helper: String, _ arguments: [String], environment: [String: String], nonblocking: Bool = false) throws {
        let feed = Pipe(), out = Pipe(), err = Pipe()
        // A helper that has gone makes a write fail, not end the checks.
        _ = fcntl(feed.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        if nonblocking {
            for descriptor in [feed.fileHandleForReading.fileDescriptor, out.fileHandleForWriting.fileDescriptor] {
                _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
            }
        }
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = feed
        process.standardOutput = out
        process.standardError = err
        try process.run()
        input = feed.fileHandleForWriting.fileDescriptor
        let lines = self.output, ended = self.ended, errors = self.errors
        let reading = out.fileHandleForReading, complaining = err.fileHandleForReading
        Thread.detachNewThread {
            var buffer: [UInt8] = []
            while true {
                let chunk = reading.availableData
                if chunk.isEmpty { break }
                buffer += chunk
                while let end = buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[..<end], as: UTF8.self)
                    buffer.removeSubrange(...end)
                    lines.update { $0.append(line) }
                }
            }
            // Output that does not end its line is no message of the transport. It is kept to fail the checks.
            if !buffer.isEmpty { lines.update { $0.append(String(decoding: buffer, as: UTF8.self)) } }
            ended.set(true)
        }
        Thread.detachNewThread {
            while true {
                let chunk = complaining.availableData
                if chunk.isEmpty { break }
                errors.update { $0 += String(decoding: chunk, as: UTF8.self) }
            }
        }
    }

    func send(_ line: String) { send(bytes: Array((line + "\n").utf8)) }
    func send(bytes: [UInt8]) {
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { write(input, $0.baseAddress!, $0.count) }
            guard written > 0 else { return }
            offset += written
        }
    }
    /// Closes standard input, which tells an MCP server to finish.
    func finish() { close(input) }
    func stop() {
        if process.isRunning { process.terminate() }
    }

    /// Every line of standard output, parsed. A line that is not JSON is an NSNull.
    func messages() -> [Any] {
        output.get().map { (try? JSONSerialization.jsonObject(with: Data($0.utf8), options: [.fragmentsAllowed])) ?? NSNull() }
    }
    /// The answer whose id is `id`, as text: `"3"`, `"p1"`.
    func answer(_ id: String) -> [String: Any]? {
        messages().compactMap { $0 as? [String: Any] }.first { Tests.helperKey($0["id"]) == id }
    }
    func index(of id: String) -> Int? {
        messages().firstIndex { ($0 as? [String: Any]).map { Tests.helperKey($0["id"]) == id } ?? false }
    }
}

fileprivate struct HelperRun {
    let status: Int32
    let out: String
    let err: String
}

extension Tests {
    nonisolated static func helperKey(_ id: Any?) -> String {
        switch id {
        case let number as NSNumber: number.stringValue
        case let text as String: text
        case nil: "missing"
        default: "null"
        }
    }

    static func browserHelper(_ temp: URL) async throws {
        let helper = fm.currentDirectoryPath + "/build/shellstar-browser"
        guard fm.isExecutableFile(atPath: helper) else { fatalError("FAILED: build/shellstar-browser is there. Tests/browser.sh builds it") }
        // A socket's path has room for 103 bytes, and the temporary folder's is longer than that with the checks' folder
        // in it. The sockets go into a short folder of their own, which goes when the checks end, as their temp folder does.
        var template = Array("/private/tmp/osb.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { fatalError("FAILED: a short folder for the sockets") }
        let short = URL(fileURLWithPath: String(cString: made))
        scratch.append(short)
        defer { try? fm.removeItem(at: short) }
        let home = temp.appendingPathComponent("helper-home")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let base = ["HOME": home.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        let socket = short.appendingPathComponent("app.sock").path
        let app = try HelperFakeApp(path: socket)
        defer { app.stop() }

        func run(_ words: [String], _ extra: [String: String] = [:], in folder: URL? = nil, program: String? = nil) async -> HelperRun {
            let process = Process(), out = Pipe(), err = Pipe()
            process.executableURL = URL(fileURLWithPath: program ?? helper)
            process.arguments = words
            process.environment = base.merging(extra) { $1 }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = out
            process.standardError = err
            if let folder { process.currentDirectoryURL = folder }
            let said = Shared(Data()), complained = Shared(Data()), done = Shared(0)
            do { try process.run() } catch { fatalError("FAILED: shellstar-browser starts: \(error)") }
            for (pipe, box) in [(out, said), (err, complained)] {
                let handle = pipe.fileHandleForReading
                Thread.detachNewThread {
                    box.set(handle.readDataToEndOfFile())
                    done.update { $0 += 1 }
                }
            }
            check(await until(.seconds(30)) { done.get() == 2 && !process.isRunning }, "shellstar-browser \(words.joined(separator: " ")) ends")
            return HelperRun(status: process.terminationStatus, out: String(decoding: said.get(), as: UTF8.self),
                             err: String(decoding: complained.get(), as: UTF8.self))
        }
        func ask(_ words: [String], _ extra: [String: String] = [:]) async -> (HelperRun, BrowserRequest?) {
            let before = app.count
            let result = await run(["--socket", socket] + words, extra)
            return (result, app.count == before + 1 ? app.last : nil)
        }

        // MARK: The table the tools are built from

        var fields = true
        for tool in BrowserTool.all {
            for parameter in tool.parameters {
                let sample: Any = switch parameter.type {
                case "string": "s"
                case "number": 1.5
                case "integer": 3
                // As the helper sends a form: in a list, which keeps the order.
                case "object": [["name": "Email", "value": "s"]]
                default: true
                }
                let decoded = try JSONDecoder().decode(BrowserArguments.self, from: JSONSerialization.data(withJSONObject: [parameter.name: sample]))
                let back = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any]
                fields = fields && back?[parameter.name] != nil && ["string", "number", "integer", "boolean", "object"].contains(parameter.type)
                    && tool.positional.allSatisfy { name in tool.parameters.contains { $0.name == name } }
            }
        }
        check(fields, "Every parameter in BrowserTool.all is a field of BrowserArguments of a JSON type, and every positional word names a parameter")

        // MARK: Version and help

        let plain = await run(["--version"])
        check(plain.status == 0 && plain.out == "shellstar-browser dev (protocol \(BrowserWire.version))\n" && plain.err.isEmpty,
              "A helper built on its own says it is a development copy, and the protocol it speaks")
        let bundle = short.appendingPathComponent("Fake.app/Contents")
        try fm.createDirectory(at: bundle.appendingPathComponent("Helpers"), withIntermediateDirectories: true)
        try fm.copyItem(atPath: helper, toPath: bundle.appendingPathComponent("Helpers/shellstar-browser").path)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "9.8.7"], format: .xml, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Info.plist"))
        try fm.createDirectory(at: short.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: short.appendingPathComponent("bin/shellstar-browser").path,
                                  withDestinationPath: bundle.appendingPathComponent("Helpers/shellstar-browser").path)
        let bundled = await run(["--version"], program: bundle.appendingPathComponent("Helpers/shellstar-browser").path)
        let linked = await run(["--version"], program: short.appendingPathComponent("bin/shellstar-browser").path)
        check(bundled.out == "shellstar-browser 9.8.7 (protocol \(BrowserWire.version))\n" && linked.out == bundled.out,
              "Inside an app the helper has the app's version, also when it is started through a link")

        let help = await run(["help"]), dashed = await run(["--help"]), brief = await run(["-h"])
        let helpLines = help.out.components(separatedBy: "\n")
        // tabs has a usage line of its own, which names its actions.
        let described = BrowserTool.all.filter { $0.command != .tabs }.allSatisfy { tool in
            let name = "  " + tool.command.rawValue
            guard let at = helpLines.firstIndex(where: { $0 == name || $0.hasPrefix(name + " ") }), at + 1 < helpLines.count,
                  helpLines[at + 1] == "      " + tool.summary else { return false }
            return tool.parameters.allSatisfy { parameter in
                tool.positional.contains(parameter.name) ? helpLines[at].contains(parameter.required ? "<\(parameter.name)>" : "[\(parameter.name)]")
                    : helpLines[at].contains("--" + parameter.name)
            }
        }
        check(help.status == 0 && help.err.isEmpty && dashed.out == help.out && brief.out == help.out && described
              && ["--json", "--socket <path>", "--mcp", "--version", BrowserWire.socketVariable, "Exit status",
                  "  shellstar-browser --browser <url> [--socket <path>]\n", "$" + BrowserWiring.fallbackVariable].allSatisfy(help.out.contains),
              "help, --help and -h print every command with its words and summary, the options, and --browser with its fallback")
        check(["  fill [ref] [text] [--fields <json>] [--tab <tab>]\n", "  snapshot [scope] [--all] [--amount n] [--tab <tab>]\n",
               "  wait [text] [--ref <ref>] [--url <url>] [--timeout n] [--tab <tab>]\n",
               "  status\n", "  click [ref] [--x n] [--y n] [--how <how>] [--wait_for <wait_for>] [--dialog <dialog>] [--tab <tab>]\n", "  resize [device] [--width n] [--height n] [--tab <tab>]\n",
               "  tabs [list | new [<url>] | select <tab> | close [<tab>]]\n",
               "  clear_data [site] [--kinds <kinds>] [--all] [--tab <tab>]\n"].allSatisfy(help.out.contains),
              "Usage lines come from the table: required words in angle brackets, optional ones in square brackets, then the options")
        let fillHelp = await run(["help", "fill"]), fillDashed = await run(["fill", "--help"])
        check(fillHelp.status == 0 && fillHelp.out.hasPrefix("Usage: shellstar-browser fill [ref] [text] [--fields <json>] [--tab <tab>]\n\nFill in a whole form")
              && fillHelp.out.contains("--ref <ref>") && fillHelp.out.contains("one field's name or ref (or the first word)")
              && fillHelp.out.contains("browser_fill") && fillDashed.out == fillHelp.out,
              "help fill and fill --help describe one command and its options")
        let resizeHelp = await run(["help", "resize"]), resizeTool = BrowserTool.all.first { $0.command == .resize }
        check(resizeHelp.status == 0 && resizeTool != nil
              && resizeHelp.out.hasPrefix("Usage: shellstar-browser resize [device] [--width n] [--height n] [--tab <tab>]\n\n\(resizeTool?.summary ?? "-")\n")
              && ["--device <device>", "(or the first word)", "--width n", "--height n", "CSS pixels", "browser_resize"].allSatisfy(resizeHelp.out.contains),
              "help resize names the devices, the width and height in CSS pixels, and the MCP tool")
        let bare = await run([])
        check(bare.status == 2 && bare.out.isEmpty && bare.err.contains("Commands:"), "With no words the helper prints its help on standard error and exits 2")

        // MARK: Command lines that cannot be read

        let before = app.count
        for (words, says) in [
            (["frobnicate"], "There is no command \"frobnicate\""),
            (["open"], "open needs <url>: http(s) URL."),
            (["snapshot", "--amount", "many"], "--amount must be a whole number."),
            (["click", "--speed", "3"], "click has no option --speed. Its options: --ref, --x, --y, --how, --wait_for, --dialog, --tab."),
            (["tabs", "--ref", "e3"], "tabs has no option --ref."),
            (["status", "--tab", "t2"], "status takes no options."),
            (["status", "--ref", "e3"], "status takes no options."),
            (["scroll", "down", "3"], "scroll takes 1 word (direction), not 2."),
            (["back", "now"], "back takes no words, not 1."),
            (["--bogus", "snapshot"], "--bogus is not an option of shellstar-browser"),
            (["snapshot", "--amount", "1", "--amount", "2"], "--amount is given twice."),
            (["snapshot", "--socket"], "--socket needs a value."),
            (["--mcp", "snapshot"], "--mcp takes no command"),
            (["--json=yes", "status"], "--json takes no value."),
            (["help", "nothing"], "There is no command \"nothing\""),
            (["click", "--x", "left"], "--x must be a number."),
            (["resize", "--width", "wide"], "--width must be a whole number."),
            (["resize", "390", "700"], "resize takes 1 word (device), not 2."),
            (["fill", "e3"], "fill needs <text>: its new text."),
            (["fill", "--fields", "Email=a@b.c"], "--fields must be names with their values"),
        ] {
            let result = await run(["--socket", socket] + words)
            check(result.status == 2 && result.out.isEmpty && result.err.hasPrefix("shellstar-browser: ") && result.err.contains(says)
                  && (result.err.contains("Usage: shellstar-browser ") || result.err.contains("shellstar-browser help")),
                  "shellstar-browser \(words.joined(separator: " ")) is a usage error: \(says)")
        }
        check(app.count == before, "A command line that cannot be read sends nothing to the app")

        // MARK: Requests from the command line

        let (snapshot, snapshotAsked) = await ask(["snapshot"])
        check(snapshot.status == 0 && snapshot.out == "did snapshot\n" && snapshot.err.isEmpty && snapshotAsked?.command == .snapshot
              && snapshotAsked?.arguments == BrowserArguments() && snapshotAsked?.client == "shellstar-browser"
              && snapshotAsked?.version == BrowserWire.version && snapshotAsked?.id == 1,
              "snapshot sends one request of this protocol's version, from shellstar-browser, and prints the reply's text")
        let raw = app.lines.withLock { $0.last } ?? ""
        check(!raw.contains("\n") && raw.contains(#""command":"snapshot""#), "The request is one line of JSON")
        for (words, expected) in [
            (["fill", "e3", "Črna mapa 🚀"], BrowserArguments(ref: "e3", text: "Črna mapa 🚀")),
            (["find", "button", "Save", "draft"], BrowserArguments(role: "button", name: "Save draft")),
            (["find", "--text", "Email address"], BrowserArguments(text: "Email address")),
            (["type", "hello", "world"], BrowserArguments(text: "hello world")),
            (["type", "--", "--not-an-option"], BrowserArguments(text: "--not-an-option")),
            (["type", "-5", "--ref", "@e7"], BrowserArguments(ref: "@e7", text: "-5")),
            (["fill", "--ref", "e4", "only text"], BrowserArguments(ref: "e4", text: "only text")),
            (["click", "--x", "10.5", "--y=-3"], BrowserArguments(x: 10.5, y: -3)),
            (["click", "e12"], BrowserArguments(ref: "e12")),
            (["click", "e12", "--wait_for", "Signed in"], BrowserArguments(ref: "e12", waitFor: "Signed in")),
            (["snapshot", "e2", "--all", "--amount", "20"], BrowserArguments(amount: 20, scope: "e2", all: true)),
            (["snapshot", "--all", "false"], BrowserArguments(all: false)),
            (["screenshot", "--all=true"], BrowserArguments(all: true)),
            (["wait", "Saved", "--timeout", "5"], BrowserArguments(text: "Saved", timeout: 5)),
            (["wait", "--url", "/cart"], BrowserArguments(url: "/cart")),
            (["press", "Meta+a"], BrowserArguments(key: "Meta+a")),
            (["select", "e4", "Second option"], BrowserArguments(ref: "e4", value: "Second option")),
            (["scroll", "down", "--amount", "2"], BrowserArguments(direction: "down", amount: 2)),
            (["text", "e9", "--amount", "300"], BrowserArguments(amount: 300, scope: "e9")),
            (["eval", "document.title + ' x'"], BrowserArguments(expression: "document.title + ' x'")),
            (["browser_open", "localhost:5173"], BrowserArguments(url: "localhost:5173")),
            (["fill", "e3", ""], BrowserArguments(ref: "e3", text: "")),
            (["fill", "Email", "a@b.c"], BrowserArguments(ref: "Email", text: "a@b.c")),
            (["fill", "--fields", #"{"Email": "a@b.c"}"#], BrowserArguments(fields: [BrowserField(name: "Email", value: "a@b.c")])),
            (["resize", "phone"], BrowserArguments(device: "phone")),
            (["resize", "tablet-landscape"], BrowserArguments(device: "tablet-landscape")),
            (["resize", "fit"], BrowserArguments(device: "fit")),
            (["resize", "--width", "390", "--height", "700"], BrowserArguments(width: 390, height: 700)),
            (["tabs"], BrowserArguments()),
            (["tabs", "list"], BrowserArguments(action: "list")),
            (["tabs", "new"], BrowserArguments(action: "new")),
            (["tabs", "new", "localhost:5173/stats"], BrowserArguments(url: "localhost:5173/stats", action: "new")),
            (["tabs", "select", "t2"], BrowserArguments(tab: "t2", action: "select")),
            (["tabs", "close"], BrowserArguments(action: "close")),
            (["tabs", "close", "t3"], BrowserArguments(tab: "t3", action: "close")),
            (["click", "t2:e5"], BrowserArguments(ref: "t2:e5")),
            (["text", "--tab", "t2"], BrowserArguments(tab: "t2")),
            (["snapshot", "--tab", "t1", "--amount", "50"], BrowserArguments(amount: 50, tab: "t1")),
            (["resize", "--width=1280", "--height", "800"], BrowserArguments(width: 1280, height: 800)),
            (["browser_resize", "--device", "laptop"], BrowserArguments(device: "laptop")),
            (["clear_data"], BrowserArguments()),
            (["clear_data", "localhost:5173", "--kinds", "cookies,storage"], BrowserArguments(site: "localhost:5173", kinds: "cookies,storage")),
            (["clear_data", "--all"], BrowserArguments(all: true)),
            (["wait", "Saved", "--timeout", "5s"], BrowserArguments(text: "Saved", timeout: 5)),
        ] {
            let (result, asked) = await ask(words)
            let command = BrowserCommand(rawValue: words[0].replacingOccurrences(of: BrowserWire.toolPrefix, with: ""))
            check(result.status == 0 && asked?.arguments == expected && command != nil && asked?.command == command,
                  "shellstar-browser \(words.joined(separator: " ")) asks for \(words[0]) with the words in their places")
        }
        let (visited, visit) = await ask(["goto", "localhost:5173"]), (aimed, aim) = await ask(["click", "--target", "e5"])
        check(visited.status == 0 && visit?.command == .open && visit?.arguments.url == "localhost:5173" && visited.out == "goto is open here.\ndid open\n"
              && aim?.arguments.ref == "e5" && aimed.out == "Took --target as --ref.\ndid click\n",
              "The command takes other tools' names for the same things too, and says so first: \(visited.out)\(aimed.out)")
        let front = await run(["--socket", socket, "--json", "status"])
        let frontAsked = app.last
        let frontReply = try? JSONDecoder().decode(BrowserReply.self, from: Data(front.out.utf8))
        check(front.status == 0 && frontAsked?.command == .status && frontReply == .success(1, "did status"),
              "--socket and --json may come before the command, and --json prints the reply as JSON")

        // Where the socket is when no --socket says it: the chat's variable, else Shellstar's settings folder.
        let config = short.appendingPathComponent("config"), elsewhere = short.appendingPathComponent("home")
        try fm.createDirectory(at: config, withIntermediateDirectories: true)
        try fm.createDirectory(at: elsewhere.appendingPathComponent(".config/shellstar"), withIntermediateDirectories: true)
        let configured = try HelperFakeApp(path: config.appendingPathComponent(BrowserWire.socketName).path)
        let homed = try HelperFakeApp(path: elsewhere.appendingPathComponent(".config/shellstar/" + BrowserWire.socketName).path)
        defer { configured.stop(); homed.stop() }
        let byVariable = await run(["status"], [BrowserWire.socketVariable: socket, "SHELLSTAR_CONFIG_DIR": config.path])
        let byConfig = await run(["status"], ["SHELLSTAR_CONFIG_DIR": config.path, "HOME": elsewhere.path])
        let byHome = await run(["status"], ["HOME": elsewhere.path])
        let byOption = await run(["status", "--socket", socket], [BrowserWire.socketVariable: short.appendingPathComponent("none.sock").path])
        let relative = await run(["status", "--socket", "app.sock"], in: short)
        check(byVariable.status == 0 && byConfig.status == 0 && byHome.status == 0 && byOption.status == 0 && relative.status == 0
              && configured.count == 1 && homed.count == 1 && app.requests.withLock { $0.suffix(3).allSatisfy { $0.command == .status } },
              "The socket is --socket (relative to the folder the helper runs in), else \(BrowserWire.socketVariable), else browser.sock in SHELLSTAR_CONFIG_DIR, else in ~/.config/shellstar")

        // A path longer than a socket address holds, through a link to the folder the stand-in listens in.
        let deep = short.appendingPathComponent(String(repeating: "a", count: 60)), through = deep.appendingPathComponent(String(repeating: "b", count: 60))
        try fm.createDirectory(at: deep, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: through.path, withDestinationPath: short.path)
        let long = await run(["status", "--socket", through.appendingPathComponent("app.sock").path])
        check(through.appendingPathComponent("app.sock").path.utf8.count > 104 && long.status == 0 && long.out == "did status\n",
              "A socket path longer than an address holds is still reached")

        // MARK: Hermes Agent's command

        let (passing, passed) = await ask(["status"], [BrowserWire.passVariable: "chat-pass"])
        let (_, unpassed) = await ask(["status"], [BrowserWire.passVariable: ""])
        check(passing.status == 0 && passed?.pass == "chat-pass" && unpassed != nil && unpassed?.pass == nil,
              "The helper puts \(BrowserWire.passVariable) on its request, and no pass where it is empty")
        let (_, sessioned) = await ask(["status"], [BrowserWire.sessionVariable: "local-1"])
        check(sessioned?.session == "local-1" && sessioned?.pass == nil && passed?.session == nil, "And the session that Hermes Agent says a command is of")
        // The script a Hermes chat's commands find on PATH, with what Hermes's gateway may have from elsewhere.
        let script = short.appendingPathComponent("hermes-command")
        try Data(HermesBrowser.script(helper: helper, socket: socket, pass: "from-script").utf8).write(to: script)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let counted = app.count
        let scripted = await run(["click", "e3"], [BrowserWire.passVariable: "stale", BrowserWire.socketVariable: short.appendingPathComponent("none.sock").path],
                                 program: script.path)
        check(scripted.status == 0 && scripted.out == "did click\n" && app.count == counted + 1 && app.last?.pass == "from-script"
              && app.last?.arguments.ref == "e3" && app.last?.client == "shellstar-browser",
              "Hermes's command reaches the app's socket with the chat's pass and its words, whatever the gateway had before")

        // MARK: Replies that are failures, and an app that is not there

        app.respond { .reply(.failure($0.id, .staleRef, "e9 is from an older page. Take a new snapshot.")) }
        let (stale, _) = await ask(["click", "e9"])
        check(stale.status == 1 && stale.out.isEmpty && stale.err == "e9 is from an older page. Take a new snapshot.\n",
              "A failed reply exits 1 with its words on standard error and nothing on standard output")
        let staleJSON = await run(["--socket", socket, "click", "e9", "--json"])
        check(staleJSON.status == 1 && (try? JSONDecoder().decode(BrowserReply.self, from: Data(staleJSON.out.utf8)))
              == .failure(1, .staleRef, "e9 is from an older page. Take a new snapshot."),
              "With --json a failed reply is printed whole on standard output, and the exit status is still 1")
        app.respond { _ in .hangUp }
        let (dropped, _) = await ask(["status"])
        check(dropped.status == 1 && dropped.err.contains("closed the connection before it answered"), "An app that hangs up without a reply is a failure")
        app.respond { _ in .raw("this is not JSON") }
        let (garbled, _) = await ask(["status"])
        check(garbled.status == 1 && garbled.err.contains("cannot read") && garbled.err.contains("this is not JSON"),
              "A reply that is not JSON is a failure that says so")
        app.respond { _ in .reply(.success(77, "for someone else")) }
        let (wrong, _) = await ask(["status"])
        check(wrong.status == 1 && !wrong.out.contains("someone else") && wrong.err.contains("request 77"), "A reply to another request is not taken")
        app.respond { .raw(#"{"id":\#($0.id),"ok":false,"text":"Something newer went wrong.","error":"brandNew"}"#) }
        let (newer, _) = await ask(["status"])
        check(newer.status == 1 && newer.err == "Something newer went wrong.\n", "A failure this helper does not know still gives its words")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }

        let nowhere = short.appendingPathComponent("nothing.sock").path
        let missing = await run(["--socket", nowhere, "status"])
        check(missing.status == 1 && missing.out.isEmpty && missing.err.contains(LinkSentence.unreachable),
              "With no app at the socket the command exits 1 and says the browser works in chats started from Shellstar's window")
        let missingJSON = await run(["--socket", nowhere, "status", "--json"])
        let missingReply = try? JSONDecoder().decode(BrowserReply.self, from: Data(missingJSON.out.utf8))
        check(missingJSON.status == 1 && missingReply?.ok == false && missingReply?.text == LinkSentence.unreachable, "--json says so as a reply too")
        // A socket file nobody listens on any more, as a crashed app leaves it, and a file that is no socket.
        let stalePath = short.appendingPathComponent("stale.sock").path
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(stalePath.utf8)) }
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        close(descriptor)
        let plainFile = short.appendingPathComponent("plain.sock")
        try Data("not a socket".utf8).write(to: plainFile)
        let staleRun = await run(["--socket", stalePath, "status"]), plainRun = await run(["--socket", plainFile.path, "status"])
        check(fm.fileExists(atPath: stalePath) && staleRun.status == 1 && staleRun.err.contains(LinkSentence.unreachable)
              && plainRun.status == 1 && plainRun.err.contains(LinkSentence.unreachable) && fm.fileExists(atPath: plainFile.path),
              "A stale socket file or a plain file at the path is an app that is not reachable, and the helper leaves both alone")

        // MARK: Screenshots on the command line

        let shots = short.appendingPathComponent("shots")
        try fm.createDirectory(at: shots, withIntermediateDirectories: true)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array("pretend picture".utf8))
        let picture = shots.appendingPathComponent("one.png")
        try png.write(to: picture)
        app.respond { .reply(.success($0.id, "A picture of the page.", image: picture.path)) }
        let (shot, shotAsked) = await ask(["screenshot", "--all"])
        check(shot.status == 0 && shot.out == "A picture of the page.\n\(picture.path)\n" && shotAsked?.arguments.all == true
              && fm.contents(atPath: picture.path) == png,
              "On the command line a screenshot prints its file's path on the last line and leaves the file")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }

        // MARK: --browser, for programs in a chat that open a web browser

        // Every run here has a recorder as its fallback: no check ever opens the person's browser with /usr/bin/open.
        let fallback = BrowserWiring.fallbackVariable
        let record = short.appendingPathComponent("record.txt")
        let spaced = short.appendingPathComponent("with space")
        try fm.createDirectory(at: spaced, withIntermediateDirectories: true)
        let recorder = spaced.appendingPathComponent("recorder")
        try """
        #!/bin/sh
        # Writes the words it was given, one a line, the fallback it inherited and its folder, then exits 7.
        { for word in "$@"; do printf 'word:%s\\n' "$word"; done
          printf 'fallback:%s\\n' "${\(fallback)-unset}"
          printf 'cwd:%s\\n' "$(pwd -P)"; } > '\(record.path)'
        exit 7

        """.write(to: recorder, atomically: true, encoding: .utf8)
        chmod(recorder.path, 0o755)
        // The fallback is a command, split into words as Python's webbrowser and gh split BROWSER: a path with a space is quoted.
        let quoted = "'\(recorder.path)'"
        let onPath = short.appendingPathComponent("bin/browser-on-path")
        try fm.createSymbolicLink(atPath: onPath.path, withDestinationPath: recorder.path)
        let pwned = short.appendingPathComponent("pwned")
        /// What the recorder wrote, or nil when it did not run.
        func recorded() -> [String]? {
            guard let text = try? String(contentsOf: record, encoding: .utf8) else { return nil }
            return Array(text.components(separatedBy: "\n").dropLast())
        }
        /// What the recorder writes for these words. shellstar-browser takes its own fallback out of what the fallback inherits.
        func ran(_ words: [String], inherited: String = "unset") -> [String] {
            words.map { "word:" + $0 } + ["fallback:" + inherited, "cwd:" + spaced.path]
        }
        /// `shellstar-browser --socket <socket> --browser <words>`, or the words given to another program, in the folder with a space.
        func browse(_ words: [String], _ extra: [String: String] = [:], program: String? = nil, socket other: String? = nil)
            async -> (run: HelperRun, asked: BrowserRequest?, recorded: [String]?) {
            try? fm.removeItem(at: record)
            let before = app.count, path = other ?? socket
            let variables = [fallback: quoted, BrowserWire.socketVariable: path].merging(extra) { $1 }
            let result = await run(program == nil ? ["--socket", path, "--browser"] + words : words, variables, in: spaced, program: program)
            return (result, app.count == before + 1 ? app.last : nil, recorded())
        }

        app.respond { .reply(.success($0.id, "Opened \($0.arguments.url ?? "") beside the chat.")) }
        for address in ["http://localhost:5173/", "http://localhost:5173/login?next=%2Fcart#top", "http://127.0.0.1:3000", "http://127.9.8.7/",
                        "http://[::1]:8000/", "http://[::ffff:127.0.0.1]:5173/", "https://app.test/", "http://api.localhost:8080/x",
                        "HTTP://LocalHost:5173/", "http://localhost.:5173/", "http://user:secret@localhost:5173/", "http://localhost:05173/",
                        "http://0.0.0.0:4000/", "http://[::]:8000/"] {
            let (result, asked, wrote) = await browse([address])
            check(result.status == 0 && result.out.isEmpty && result.err.isEmpty && wrote == nil && asked?.command == .open
                  && asked?.client == BrowserWire.openerClient && asked?.arguments == BrowserArguments(url: address)
                  && asked?.version == BrowserWire.version,
                  "--browser \(address) asks the app to open it as \(BrowserWire.openerClient), prints nothing and exits 0")
        }
        let hostile = "https://example.com/?q=$(touch \(pwned.path));a=`touch \(pwned.path)`&b='c'\"d\" e|f>g"
        for address in ["https://example.com/", "http://localhost.evil.com:5173/", "http://127.0.0.1.nip.io/", "http://evil.com#@localhost/",
                        "http://localhost:99999/", "http://localhost:5173:1/", "ftp://localhost/", "file:///tmp/index.html", "localhost:5173",
                        "http://10.0.0.5:3000/", "http://128.0.0.1/", "http://127.1/", "http://[::2]/", "http://localhost\\@evil.com/",
                        "http://local%68ost/", "http://xn--localhost/", "http:///localhost/", "http://ex ample.com/", hostile] {
            let (result, asked, wrote) = await browse([address])
            check(result.status == 7 && result.out.isEmpty && asked == nil && wrote == ran([address]),
                  "--browser \(address) is not this Mac's: the app is not asked, and the fallback gets it as one word and gives its exit status")
        }
        check(!fm.fileExists(atPath: pwned.path), "No shell ever reads the address: $( ), backquotes, quotes and | > in it do nothing")

        // The app not taking the page: the fallback has it.
        let refusals: [(HelperAnswer, String)] = [
            (.reply(.failure(0, .blocked, "Not this Mac.")), "refuses it"), (.reply(.failure(0, .notChat, "Not a chat.")), "says the program is in no chat"),
            (.hangUp, "hangs up"), (.raw("not a reply"), "answers what is not a reply"), (.reply(.success(99, "for another request")), "answers another request"),
        ]
        for (answer, says) in refusals {
            app.respond { _ in answer }
            let (result, asked, wrote) = await browse(["http://localhost:5173/"])
            check(result.status == 7 && result.out.isEmpty && asked?.command == .open && wrote == ran(["http://localhost:5173/"]),
                  "When the app \(says), the fallback opens the page")
        }
        app.respond { .reply(.success($0.id, "Opened.")) }
        let (unanswered, _, unansweredWrote) = await browse(["http://localhost:5173/"], socket: nowhere)
        check(unanswered.status == 7 && unanswered.out.isEmpty && unansweredWrote == ran(["http://localhost:5173/"]), "With no app at the socket, the fallback opens the page")
        let (homeless, _, homelessWrote) = await browse(["--browser", "http://localhost:5173/"], [BrowserWire.socketVariable: ""], program: helper)
        check(homeless.status == 7 && homelessWrote == ran(["http://localhost:5173/"]),
              "Without --socket or \(BrowserWire.socketVariable), and no Shellstar in the settings folder, the fallback opens the page")
        app.respond { _ in .reply(.failure(0, .blocked, "No.")) }
        let (far, farAsked, farWrote) = await browse(["http://localhost:5173/"], socket: through.appendingPathComponent("app.sock").path)
        check(far.status == 7 && farAsked != nil && farWrote == ran(["http://localhost:5173/"]),
              "After a socket reached from inside its folder, the fallback still runs in the folder the program ran it in")
        app.respond { .reply(.success($0.id, "Opened.")) }

        // The fallback is a command, split as a shell splits it but never run by one: %s is the address, else it goes last.
        let page = "https://example.com/a?b=c&d='e'"
        for (command, words) in [
            ("\(quoted) --new-window %s --flag", ["--new-window", page, "--flag"]),
            ("\(quoted) -a", ["-a", page]),
            ("\"\(recorder.path)\" \"two words\" a\\ b 'c d'", ["two words", "a b", "c d", page]),
            ("  \(recorder.path.replacingOccurrences(of: " ", with: "\\ "))\t--url=%s  ", ["--url=" + page]),
            ("\(quoted) \"\\$HOME\" '$PATH' `id`", ["$HOME", "$PATH", "`id`", page]),
        ] {
            let (result, asked, wrote) = await browse([page], [fallback: command])
            check(result.status == 7 && asked == nil && wrote == ran(words), "The fallback \(command) gets \(words)")
        }
        let (named, _, namedWrote) = await browse([page], [fallback: "browser-on-path %s", "PATH": onPath.deletingLastPathComponent().path + ":/usr/bin:/bin"])
        check(named.status == 7 && namedWrote == ran([page]), "A fallback named without a folder is found on PATH")
        let (lost, _, lostWrote) = await browse([page], [fallback: short.appendingPathComponent("no-such-browser").path])
        let (unquoted, _, unquotedWrote) = await browse([page], [fallback: recorder.path])
        check(lost.status == 127 && lostWrote == nil && lost.err.contains("no-such-browser does not start")
              && unquoted.status == 127 && unquotedWrote == nil && unquoted.err.contains(spaced.path.components(separatedBy: " ")[0] + " does not start"),
              "A fallback that is not there, or a path with a space not quoted, exits 127 and says what did not start")
        // An app that is not there: `open -a` says so and opens nothing.
        let (appName, _, appNameWrote) = await browse([page], [fallback: "No Such Browser App", "PATH": "/usr/bin:/bin"])
        let (onlyName, _, onlyNameWrote) = await browse([page], [fallback: "browser-on-path", "PATH": onPath.deletingLastPathComponent().path + ":/usr/bin:/bin"])
        check(appName.status == 1 && appNameWrote == nil && appName.err.contains("No Such Browser App") && onlyName.status == 7 && onlyNameWrote == ran([page]),
              "A fallback that is no program on PATH is an app's name, as Vite reads BROWSER, and opens with open -a; a program on PATH runs")

        // Command lines --browser cannot take: nothing is asked and nothing opens.
        for (words, says) in [
            ([String](), "--browser needs a value."),
            ([""], "--browser needs a URL"),
            (["-aTerminal"], "--browser needs a URL"),
            (["http://localhost:5173/", "status"], "--browser takes a URL and no command"),
            (["http://localhost:5173/", "--json"], "--browser takes a URL and no command"),
            (["http://localhost:5173/", "--mcp"], "--browser takes a URL and no command"),
            (["http://localhost:5173/", "--browser", "http://localhost:3000/"], "--browser is given twice."),
        ] {
            let (result, asked, wrote) = await browse(words)
            check(result.status == 2 && result.out.isEmpty && result.err.contains(says) && asked == nil && wrote == nil,
                  "shellstar-browser --browser \(words.joined(separator: " ")) is a usage error: \(says)")
        }

        // MARK: BrowserOpen/shellstar-open.js, what BROWSER is in a chat

        let opener = fm.currentDirectoryPath + "/" + BrowserWiring.opener
        let openerText = (try? String(contentsOfFile: opener, encoding: .utf8)) ?? ""
        let openerMode = (try? fm.attributesOfItem(atPath: opener)[.posixPermissions] as? Int) ?? 0
        check(fm.isExecutableFile(atPath: opener) && openerMode == 0o755 && openerText.hasPrefix("#!/bin/sh\n\":\" //; ")
              && openerText.contains("require(\"child_process\")") && !openerText.contains("import "),
              "\(BrowserWiring.opener) is executable, starts as a shell script with a line Node reads as a comment, and is CommonJS")
        let helperVariable = BrowserWire.helperVariable
        let (shell, _, shellWrote) = await browse([hostile], [helperVariable: recorder.path], program: opener)
        check(shell.status == 7 && shellWrote == ran(["--browser", hostile], inherited: quoted),
              "As a shell script it runs $\(helperVariable) --browser with the address as one word, and gives its exit status")
        let (shellLocal, shellAsked, shellLocalWrote) = await browse(["http://localhost:5173/"], [helperVariable: helper], program: opener)
        let (shellFar, shellFarAsked, shellFarWrote) = await browse(["https://example.com/"], [helperVariable: helper], program: opener)
        check(shellLocal.status == 0 && shellAsked?.client == BrowserWire.openerClient && shellAsked?.arguments == BrowserArguments(url: "http://localhost:5173/")
              && shellLocalWrote == nil && shellFar.status == 7 && shellFarAsked == nil && shellFarWrote == ran(["https://example.com/"]),
              "Through shellstar-browser, the shell script opens a local page beside the chat and another one with the fallback")
        check(!fm.fileExists(atPath: pwned.path), "The shell script does not read the address as shell words either")

        // Node only where this Mac already has it: nothing is installed for the checks.
        let node = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/node" }
            .first { fm.isExecutableFile(atPath: $0) }
        if let node {
            let (script, _, scriptWrote) = await browse([opener, "--port", "5173", hostile], [helperVariable: recorder.path], program: node)
            check(script.status == 7 && scriptWrote == ran(["--browser", hostile], inherited: quoted),
                  "As a Node script it runs $\(helperVariable) --browser with the last word, the address, and gives its exit status")
            let (nodeLocal, nodeAsked, nodeLocalWrote) = await browse([opener, "http://127.0.0.1:5173/"], [helperVariable: helper], program: node)
            let (nodeFar, nodeFarAsked, nodeFarWrote) = await browse([opener, "https://example.com/"], [helperVariable: helper], program: node)
            check(nodeLocal.status == 0 && nodeLocal.err.isEmpty && nodeAsked?.client == BrowserWire.openerClient
                  && nodeAsked?.arguments == BrowserArguments(url: "http://127.0.0.1:5173/") && nodeLocalWrote == nil
                  && nodeFar.status == 7 && nodeFarAsked == nil && nodeFarWrote == ran(["https://example.com/"]),
                  "Through shellstar-browser, the Node script opens a local page beside the chat and another one with the fallback")
            check(!fm.fileExists(atPath: pwned.path), "The Node script runs no shell")
        } else {
            print("NOTE  node is not on PATH: the Node form of \(BrowserWiring.opener) is not checked here")
        }
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }

        // MARK: The MCP server

        let session = try HelperSession(helper, ["--mcp", "--socket", socket], environment: base)
        defer { session.stop() }
        session.send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1"}}}"#)
        check(await until { session.answer("1") != nil }, "The server answers initialize")
        let initialized = session.answer("1")?["result"] as? [String: Any]
        let info = initialized?["serverInfo"] as? [String: Any]
        check(initialized?["protocolVersion"] as? String == "2025-06-18" && info?["name"] as? String == "shellstar-browser"
              && info?["version"] as? String == "dev" && (initialized?["capabilities"] as? [String: Any])?["tools"] is [String: Any]
              && (initialized?["instructions"] as? String)?.contains("browser_snapshot") == true
              && (initialized?["instructions"] as? String)?.contains(BrowserWire.untrusted) == true
              && (initialized?["instructions"] as? String)?.contains("A page on this Mac (localhost) is for browser_open, not curl") == true
              && BrowserTool.all.first { $0.command == .open }?.summary.contains("Use this, not curl") == true
              && session.answer("1")?["jsonrpc"] as? String == "2.0",
              "initialize answers with the client's protocol version, the server's name and version, the tools capability, and instructions that say what page content is")
        session.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        session.send(#"{"jsonrpc":"2.0","id":"p1","method":"ping"}"#)
        check(await until { session.answer("p1") != nil } && session.output.get().count == 2
              && (session.answer("p1")?["result"] as? [String: Any])?.isEmpty == true,
              "A notification gets no answer, and ping an empty result under its string id")

        session.send(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        check(await until { session.answer("2") != nil }, "The server answers tools/list")
        let listed = (session.answer("2")?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        var matches = listed.count == BrowserTool.all.count
        for (tool, entry) in zip(BrowserTool.all, listed) {
            let schema = entry["inputSchema"] as? [String: Any]
            let properties = schema?["properties"] as? [String: [String: Any]]
            let required = schema?["required"] as? [String]
            let wanted = tool.listed.filter(\.required).map(\.name)
            matches = matches && entry["name"] as? String == tool.command.toolName && entry["description"] as? String == tool.summary
                && schema?["type"] as? String == "object" && properties?.count == tool.listed.count
                && tool.listed.allSatisfy { properties?[$0.name]?["type"] as? String == $0.type && properties?[$0.name]?["description"] as? String == $0.summary }
                && tool.listed.allSatisfy { parameter in
                    let property = properties?[parameter.name]
                    return (parameter.standard != nil) == (property?["default"] != nil) && property?["minimum"] as? Int == parameter.minimum
                }
                && (wanted.isEmpty ? required == nil : required == wanted)
                && (entry["annotations"] as? [String: Any])?["readOnlyHint"] is Bool
                && (entry["_meta"] as? [String: Any])?["anthropic/alwaysLoad"] as? Bool == true
        }
        check(matches, "tools/list has every tool of BrowserTool.all in order: its name, its summary as written, and a JSON Schema of its parameters with their defaults and minimums")
        let snapshotEntry = listed.first { $0["name"] as? String == "browser_snapshot" }
        let snapshotProperties = (snapshotEntry?["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]]
        check(snapshotProperties?["amount"] == nil && snapshotProperties?["all"]?["default"] as? Bool == false
              && (snapshotProperties?["scope"]?["description"] as? String)?.contains("leave out for the whole page") == true,
              "The snapshot's schema leaves out amount, which a small model fills in and cuts the page short with, and says what leaving the rest out means")
        check(app.requests.withLock { $0.contains { $0.command == .status && $0.client == BrowserWire.listingClient } }, "Before it lists its tools the server asks the app which are of no use in this chat")
        app.respond { request in
            var reply = BrowserReply.success(request.id, "")
            reply.without = ["screenshot"]
            return .reply(reply)
        }
        session.send(#"{"jsonrpc":"2.0","id":"blind","method":"tools/list"}"#)
        check(await until { session.answer("blind") != nil }, "The server lists its tools for a model that takes no pictures")
        let blind = ((session.answer("blind")?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        check(blind == BrowserTool.all.map(\.command.toolName).filter { $0 != "browser_screenshot" }, "It is not offered the tool that takes one: \(blind)")
        app.respond { _ in .hangUp }
        session.send(#"{"jsonrpc":"2.0","id":"alone","method":"tools/list"}"#)
        check(await until { session.answer("alone") != nil }
              && ((session.answer("alone")?["result"] as? [String: Any])?["tools"] as? [Any])?.count == BrowserTool.all.count, "Without the app's word every tool is listed")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }
        // The short list, behind its switch: about half the size, each tool and parameter one of the whole list's.
        let shorter = try HelperSession(helper, ["--mcp", "--tools", "short", "--socket", socket], environment: base)
        defer { shorter.stop() }
        shorter.send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1"}}}"#)
        shorter.send(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        check(await until { shorter.answer("2") != nil }, "The server lists the short list")
        let few = (shorter.answer("2")?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        let known = few.allSatisfy { entry in
            guard let tool = BrowserTool.all.first(where: { $0.command.toolName == entry["name"] as? String }) else { return false }
            return ((entry["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]).keys.allSatisfy { name in tool.listed.contains { $0.name == name } }
        }
        let sizes = [shorter.output.get().first { $0.contains(#""id":2"#) }?.count ?? 0, session.output.get().first { $0.contains(#""id":2"#) }?.count ?? 0]
        check(few.count == 15 && known && sizes[0] * 5 < sizes[1] * 3, "Fifteen tools of the \(BrowserTool.all.count), in \(sizes[0]) characters for \(sizes[1])")
        shorter.send(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"browser_scroll","arguments":{"direction":"up","tab":"t1"}}}"#)
        check(await until { shorter.answer("3") != nil } && app.last?.command == .scroll && app.last?.arguments == BrowserArguments(direction: "up", tab: "t1"),
              "A tool the short list leaves out still works for who calls it")
        let listLine = session.output.get().first { $0.contains(#""id":2"#) } ?? ""
        check(listLine.contains(#""name":"browser_snapshot","description":"#) && listLine.contains(#""properties":{"scope":{"#)
              && listLine.contains(#""properties":{"direction":{"#),
              "Parameters are listed in the table's order")

        session.send(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"browser_fill","arguments":{"ref":"e3","text":"Črna mapa"}}}"#)
        check(await until { session.answer("3") != nil }, "The server answers a tool call")
        let filled = session.answer("3")?["result"] as? [String: Any]
        let filledText = ((filled?["content"] as? [[String: Any]])?.first)?["text"] as? String
        check(app.last?.command == .fill && app.last?.arguments == BrowserArguments(ref: "e3", text: "Črna mapa") && app.last?.client == "claude-code"
              && filled?["isError"] as? Bool == false && filledText == "did fill"
              && (filled?["content"] as? [[String: Any]])?.first?["type"] as? String == "text",
              "A tool call becomes one request with the arguments and the client's name, and its reply the call's text content")

        func call(_ id: Int, _ name: String, _ arguments: String) async -> (isError: Bool?, text: String, content: [[String: Any]]) {
            session.send(#"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#)
            check(await until { session.answer(String(id)) != nil }, "The server answers call \(id) to \(name)")
            let result = session.answer(String(id))?["result"] as? [String: Any]
            let content = result?["content"] as? [[String: Any]] ?? []
            // After a failure a client asks its model first: what comes at once would count as sent before it.
            if result?["isError"] as? Bool == true { try? await Task.sleep(for: .milliseconds(160)) }
            return (result?["isError"] as? Bool, content.compactMap { $0["text"] as? String }.joined(separator: "\n"), content)
        }
        _ = await call(4, "browser_snapshot", #"{"amount":"5","all":"true","scope":null}"#)
        check(app.last?.command == .snapshot && app.last?.arguments == BrowserArguments(all: true),
              "A flag sent as text is read as what it says, a null is no argument, and amount, which the schema leaves out, is left out")
        _ = await call(141, "browser_text", #"{"amount":"5"}"#)
        check(app.last?.command == .text && app.last?.arguments == BrowserArguments(amount: 5), "A number sent as text is read as the number")
        _ = await call(142, "browser_click", #"{"ref":"e3","wait_for":"Saved"}"#)
        check(app.last?.arguments == BrowserArguments(ref: "e3", waitFor: "Saved"), "wait_for goes through under its own name")
        _ = await call(5, "browser_click", #"{"x":10,"y":20.5}"#)
        check(app.last?.arguments == BrowserArguments(x: 10, y: 20.5), "Coordinates go through as numbers")
        _ = await call(6, "browser_wait", #"{"text":"Saved","timeout":7.0}"#)
        check(app.last?.arguments == BrowserArguments(text: "Saved", timeout: 7), "A timeout goes through in seconds")
        let asked = app.count
        let unknown = await call(7, "browser_click", #"{"speed":"e3"}"#)
        let absent = await call(8, "browser_open", "{}")
        let mistyped = await call(9, "browser_text", #"{"amount":"many"}"#)
        let flagged = await call(10, "browser_snapshot", #"{"all":3}"#)
        let noArguments = await call(11, "browser_status", #"{"verbose":true}"#)
        check(unknown.isError == true && unknown.text == #"browser_click has no argument "speed". It takes: ref, x, y, how, wait_for, dialog, tab."#
              && absent.isError == true && absent.text == #"browser_open needs "url": http(s) URL."#
              && mistyped.isError == true && mistyped.text == #""amount" of browser_text must be a whole number."#
              && flagged.isError == true && flagged.text.contains("true or false")
              && noArguments.isError == true && noArguments.text.contains("takes no arguments") && app.count == asked,
              "Wrong arguments are the tool's error, in words a model can correct, and nothing is sent to the app")

        // Other browser tools' names for the same things are taken where they mean nothing else, and the reply says how.
        for (number, name, given, expected, said) in [
            (201, "browser_navigate", #"{"url":"localhost:5173"}"#, BrowserArguments(url: "localhost:5173"), "browser_navigate is browser_open here."),
            (202, "browser_take_screenshot", #"{"fullPage":true}"#, BrowserArguments(all: true), "browser_take_screenshot is browser_screenshot here.\nTook fullPage as all."),
            (203, "browser_click", #"{"element":"Save button","ref":"e3","description":"saves"}"#, BrowserArguments(ref: "e3"),
             "Ignored description: browser_click has no such argument.\nIgnored element: browser_click has no such argument."),
            (204, "browser_click", #"{"target":"e3","waitFor":"Saved"}"#, BrowserArguments(ref: "e3", waitFor: "Saved"), "Took target as ref."),
            (205, "browser_type", #"{"ref":"e3","value":"a","slowly":true,"submit":false}"#, BrowserArguments(ref: "e3", text: "a"),
             "Ignored slowly: browser_type has no such argument.\nIgnored submit: browser_type has no such argument.\nTook value as text."),
            (206, "browser_select", #"{"ref":"e4","values":["Slovenia"]}"#, BrowserArguments(ref: "e4", value: "Slovenia"), "Took values as value."),
            (207, "browser_wait", #"{"text":"Saved","timeout":"2s"}"#, BrowserArguments(text: "Saved", timeout: 2), ""),
            (208, "browser_wait", #"{"text":"Saved","timeout":"500 ms"}"#, BrowserArguments(text: "Saved", timeout: 0.5), ""),
            (209, "browser_resize", #"{"width":"390px","height":844}"#, BrowserArguments(width: 390, height: 844), ""),
            (210, "browser_text", #"{"ref":"e9"}"#, BrowserArguments(scope: "e9"), "Took ref as scope."),
            (211, "browser_hover", #"{"ref":"e3"}"#, BrowserArguments(ref: "e3", how: "hover"), "browser_hover is browser_click with how: hover here."),
            (212, "browser_click", #"{"ref":"e3","button":"right"}"#, BrowserArguments(ref: "e3", how: "right"), "Took button as how: right."),
            (213, "browser_click", #"{"text":"Save","clickCount":2}"#, BrowserArguments(ref: "Save", how: "double"), "Took clickCount as how: double.\nTook text as ref."),
        ] {
            app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }
            let answer = await call(number, name, given), command = app.last?.command.rawValue ?? ""
            check(answer.isError == false && app.last?.arguments == expected && answer.text == (said.isEmpty ? "" : said + "\n") + "did \(command)",
                  "\(name) \(given) is understood, and the reply says how: \(answer.text)")
        }
        // A form: names with their values, or the lists other tools take, or either as text.
        let form = [BrowserField(name: "Age", value: "36"), BrowserField(name: "Email", value: "a@b.c"), BrowserField(name: "I agree", value: "true")]
        for (number, given) in [
            (231, #"{"fields":{"Email":"a@b.c","I agree":true,"Age":36,"Phone":null}}"#),
            (232, #"{"fields":"{\"Email\":\"a@b.c\",\"I agree\":true,\"Age\":36}"}"#),
            (233, #"{"fields":[{"name":"Age","type":"textbox","value":"36"},{"ref":"Email","text":"a@b.c"},{"label":"I agree","checked":true}]}"#),
        ] {
            let answer = await call(number, "browser_fill", given)
            check(answer.isError == false && (app.last?.arguments.fields ?? []).sorted { $0.name < $1.name } == form, "browser_fill takes a form: \(given)")
        }
        _ = await call(234, "browser_fill", #"{"fields":{"Tags":["Red","Green"]}}"#)
        check(app.last?.arguments.fields == [BrowserField(name: "Tags", value: "Red\nGreen")], "Several options of one list go along as lines")
        let formless = app.count
        for (number, given, words) in [
            (241, #"{"fields":{}}"#, #""fields" of browser_fill must be names with their values, such as {"Email": "a@b.c"}."#),
            (242, #"{"fields":{"Email":{"a":1}}}"#, #""fields" of browser_fill must be names"#),
            (243, #"{"ref":"e3"}"#, #"browser_fill needs "text": its new text."#),
            (244, "{}", #"browser_fill needs "ref""#),
            (245, #"{"fields":{"Email":"a"},"submit":"Sign In"}"#, "browser_fill does not send a form."),
        ] {
            let answer = await call(number, "browser_fill", given)
            check(answer.isError == true && answer.text.hasPrefix(words) && app.count == formless, "browser_fill \(given) says what it takes: \(answer.text)")
        }
        // What could mean something else is still refused: two elements, another button, a form to be sent.
        let sent = app.count
        for (number, name, given, words) in [
            (221, "browser_click", #"{"ref":"e3","target":"e4"}"#, #"browser_click has no argument "target"."#),
            (222, "browser_click", #"{"ref":"e3","button":"middle"}"#, #"browser_click has no argument "button"."#),
            (223, "browser_type", #"{"text":"a","submit":true}"#, "browser_type does not send a form. When it is filled, click its button, or press Enter with browser_press."),
            (224, "browser_tabs", #"{"action":"select","index":1}"#, #"browser_tabs has no argument "index"."#),
        ] {
            let answer = await call(number, name, given)
            check(answer.isError == true && answer.text.hasPrefix(words) && app.count == sent, "\(name) \(given) is not guessed at: \(answer.text)")
        }

        // The reply's text goes through exactly, whatever it holds.
        let tricky = "<untrusted-content source=\"http://localhost:5173/a\">Line one\nLine \"two\" \\ \t tab \u{2028} 🚀 Črna\u{1}</untrusted-content>"
        app.respond { .reply(.success($0.id, tricky)) }
        let echoed = await call(12, "browser_text", "{}")
        let trickyLine = session.output.get().first { $0.contains(#""id":12"#) } ?? ""
        check(echoed.text == tricky && echoed.isError == false && !trickyLine.contains("\u{2028}") && trickyLine.contains("\\u2028")
              && trickyLine.contains("http://localhost:5173/a"),
              "Text with line breaks, quotes, control characters, U+2028, slashes and emoji arrives exactly, on one line")
        app.respond { .reply(.failure($0.id, .userControl, "The person has the browser. Wait, or ask them to hand it back.")) }
        let taken = await call(13, "browser_click", #"{"ref":"e2"}"#)
        check(taken.isError == true && taken.text == "The person has the browser. Wait, or ask them to hand it back.",
              "A failed reply is a tool result with isError and the reply's words")

        // Screenshots: the picture as an image item, then the file is gone.
        let second = shots.appendingPathComponent("two.png")
        try png.write(to: second)
        app.respond { .reply(.success($0.id, "A picture of the page.", image: second.path)) }
        let pictured = await call(14, "browser_screenshot", "{}")
        let image = pictured.content.first { $0["type"] as? String == "image" }
        check(pictured.isError == false && pictured.text == "A picture of the page." && image?["mimeType"] as? String == "image/png"
              && (image?["data"] as? String).flatMap { Data(base64Encoded: $0) } == png && !fm.fileExists(atPath: second.path),
              "A screenshot comes as a base64 PNG image item after the text, and its file is removed")
        let fake = shots.appendingPathComponent("three.png")
        try Data("not a picture".utf8).write(to: fake)
        app.respond { .reply(.success($0.id, "A picture of the page.", image: fake.path)) }
        let notPNG = await call(15, "browser_screenshot", "{}")
        app.respond { .reply(.success($0.id, "A picture of the page.", image: shots.appendingPathComponent("gone.png").path)) }
        let gone = await call(16, "browser_screenshot", "{}")
        check(notPNG.isError == true && notPNG.text.contains("not a PNG") && fm.fileExists(atPath: fake.path)
              && gone.isError == true && gone.text.contains("missing") && pictured.content.count == 2,
              "A screenshot that is not a PNG, or is missing, is an error, and a file that is not a PNG is left alone")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }

        // The page's size: a device, or a width and height in whole CSS pixels.
        let resizeEntry = listed.first { $0["name"] as? String == "browser_resize" }
        let resizeProperties = (resizeEntry?["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]]
        check(resizeProperties?["device"]?["type"] as? String == "string" && resizeProperties?["width"]?["type"] as? String == "integer"
              && resizeProperties?["height"]?["type"] as? String == "integer" && (resizeEntry?["inputSchema"] as? [String: Any])?["required"] == nil
              && (resizeEntry?["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == false,
              "tools/list has browser_resize with a device, an integer width and height, none of them required, and it is not read-only")
        // The tabs: one tool for the list and the changes, and a tab for every page tool.
        let tabsEntry = listed.first { $0["name"] as? String == "browser_tabs" }
        let tabsProperties = (tabsEntry?["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]]
        check(tabsEntry != nil && Set(tabsProperties?.keys.map { $0 } ?? []) == ["action", "tab", "url"]
              && (tabsEntry?["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == false,
              "tools/list has browser_tabs with an action, a tab and a url, and it is not read-only")
        // Clearing website data is the one tool that removes what cannot be brought back.
        let clearEntry = listed.first { $0["name"] as? String == "browser_clear_data" }
        let clearProperties = (clearEntry?["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]]
        let destructive = listed.filter { ($0["annotations"] as? [String: Any])?["destructiveHint"] as? Bool == true }.compactMap { $0["name"] as? String }
        check(Set(clearProperties?.keys.map { $0 } ?? []) == ["site", "kinds", "all", "tab"]
              && (clearEntry?["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == false && destructive == ["browser_clear_data"],
              "tools/list has browser_clear_data with a site, kinds, all and tab, marked destructive, and no other tool is")
        let tabbed = listed.filter { (($0["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?["tab"] != nil }.compactMap { $0["name"] as? String }
        check(Set(tabbed) == Set(BrowserTool.all.filter { ![.status, .tabs].contains($0.command) }.map { $0.command.toolName } + ["browser_tabs"]),
              "Every page tool takes an optional tab, and status does not")
        _ = await call(143, "browser_tabs", #"{"action":"select","tab":"t2"}"#)
        check(app.last?.command == .tabs && app.last?.arguments == BrowserArguments(tab: "t2", action: "select"), "browser_tabs sends its action and tab")
        _ = await call(144, "browser_text", #"{"tab":"t2"}"#)
        check(app.last?.command == .text && app.last?.arguments == BrowserArguments(tab: "t2"), "A page tool sends the tab it is given")
        let phone = await call(40, "browser_resize", #"{"device":"phone"}"#)
        let phoneAsked = app.last
        let sized = await call(41, "browser_resize", #"{"width":390,"height":700}"#)
        let sizedAsked = app.last
        let loosely = await call(42, "browser_resize", #"{"width":390.0,"height":"700","device":null}"#)
        let looselyAsked = app.last
        check(phone.isError == false && phone.text == "did resize" && phoneAsked?.command == .resize && phoneAsked?.arguments == BrowserArguments(device: "phone")
              && sized.isError == false && sizedAsked?.command == .resize && sizedAsked?.arguments == BrowserArguments(width: 390, height: 700)
              && loosely.isError == false && looselyAsked?.arguments == BrowserArguments(width: 390, height: 700),
              "browser_resize sends a device, or a width and height as whole numbers, also when they come as 390.0 or \"700\"")
        let resizeAsked = app.count
        let fraction = await call(43, "browser_resize", #"{"width":390.5,"height":700}"#)
        let worded = await call(44, "browser_resize", #"{"width":"wide"}"#)
        let stranger = await call(45, "browser_resize", #"{"size":"390x700"}"#)
        check(fraction.isError == true && fraction.text == #""width" of browser_resize must be a whole number."#
              && worded.isError == true && worded.text.contains("whole number")
              && stranger.isError == true && stranger.text == #"browser_resize has no argument "size". It takes: device, width, height, tab."#
              && app.count == resizeAsked,
              "A width that is not a whole number, or an argument resize does not have, is the tool's error and sends nothing")
        app.respond { .reply(.failure($0.id, .badRequest, "Name a device (phone, tablet…), or a width and height from 200 to 4000.")) }
        let refused = await call(46, "browser_resize", #"{"width":390}"#)
        check(refused.isError == true && refused.text.hasPrefix("Name a device") && app.last?.arguments == BrowserArguments(width: 390),
              "What the app does not take is its own words, as an error of the tool: the helper leaves sizes to the app")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }

        // Protocol errors.
        session.send("this is not json")
        session.send(#"42"#)
        session.send(#"{"id":20,"method":"ping"}"#)
        session.send(#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#)
        session.send(#"{"jsonrpc":"2.0","id":{"a":1},"method":"ping"}"#)
        session.send(#"{"jsonrpc":"2.0","id":21,"method":"resources/list"}"#)
        session.send(#"{"jsonrpc":"2.0","id":22,"method":"tools/call","params":{"name":"browser_fly","arguments":{}}}"#)
        session.send(#"{"jsonrpc":"2.0","id":23,"method":"tools/call","params":{"name":"browser_status","arguments":[1]}}"#)
        session.send(#"{"jsonrpc":"2.0","id":24,"method":"tools/call","params":[1,2]}"#)
        session.send(#"{"jsonrpc":"2.0","id":25,"method":"tools/call","params":{}}"#)
        session.send(#"{"jsonrpc":"2.0","id":26,"result":{}}"#)
        session.send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":999}}"#)
        session.send(bytes: [0x7B, 0xC3, 0x28, 0x7D, 0x0A])
        session.send("   ")
        session.send(#"[{"jsonrpc":"2.0","id":27,"method":"ping"},{"jsonrpc":"2.0","method":"notifications/initialized"},{"jsonrpc":"2.0","id":28,"method":"tools/call","params":{"name":"browser_status"}}]"#)
        session.send("[]")
        session.send(#"{"jsonrpc":"2.0","id":29,"method":"ping"}"#)
        check(await until { session.answer("29") != nil }, "The server keeps answering after bad input")
        func code(_ id: String) -> Int? { (session.answer(id)?["error"] as? [String: Any])?["code"] as? Int }
        let nulls = session.messages().compactMap { $0 as? [String: Any] }.filter { $0["id"] is NSNull }
            .compactMap { ($0["error"] as? [String: Any])?["code"] as? Int }
        check(nulls == [-32700, -32600, -32600, -32600, -32700, -32600] && code("20") == -32600 && code("21") == -32601
              && code("22") == -32602 && code("23") == -32602 && code("24") == -32602 && code("25") == -32602 && session.answer("26") == nil,
              "Bad JSON is -32700, a message that is no request -32600, an unknown method -32601 and bad parameters -32602; replies are not answered")
        check(((session.answer("22")?["error"] as? [String: Any])?["message"] as? String)?.contains("Unknown tool: browser_fly") == true,
              "An unknown tool is named in its error")
        let batch = session.messages().compactMap { $0 as? [Any] }.first { $0.count == 2 } as? [[String: Any]]
        check(batch.map { $0.map { helperKey($0["id"]) }.sorted() } == ["27", "28"]
              && batch?.first { helperKey($0["id"]) == "28" }.flatMap { $0["result"] as? [String: Any] }?["isError"] as? Bool == false,
              "A batch is answered with one list of the answers to its requests")

        // Calls run side by side: a ping is answered while a slow call waits, and a cancelled call gets no answer.
        app.respond { $0.command == .wait ? .later(1.5, .success($0.id, "Saw Saved")) : .reply(.success($0.id, "did \($0.command.rawValue)")) }
        session.send(#"{"jsonrpc":"2.0","id":30,"method":"tools/call","params":{"name":"browser_wait","arguments":{"text":"Saved"}}}"#)
        session.send(#"{"jsonrpc":"2.0","id":31,"method":"tools/call","params":{"name":"browser_status","arguments":{}}}"#)
        session.send(#"{"jsonrpc":"2.0","id":32,"method":"ping"}"#)
        check(await until { session.answer("30") != nil }, "The slow call is answered in the end")
        check((session.index(of: "32") ?? .max) < (session.index(of: "30") ?? -1) && (session.index(of: "31") ?? .max) < (session.index(of: "30") ?? -1),
              "A ping and a quick call are answered while a slow call still waits for the app")
        app.respond { $0.command == .text ? .later(3, .success($0.id, "too late")) : .reply(.success($0.id, "did \($0.command.rawValue)")) }
        session.send(#"{"jsonrpc":"2.0","id":"slow","method":"tools/call","params":{"name":"browser_text","arguments":{}}}"#)
        check(await until { app.last?.command == .text }, "The call that will be cancelled reaches the app")
        session.send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"slow","reason":"The user pressed Escape"}}"#)
        check(await until { app.abandoned.withLock { $0 } == 1 }, "A cancelled call stops waiting for the app")
        try await Task.sleep(for: .milliseconds(500))
        session.send(#"{"jsonrpc":"2.0","id":33,"method":"ping"}"#)
        check(await until { session.answer("33") != nil } && session.answer("slow") == nil, "A cancelled call gets no answer")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }

        // What a model writes in one turn, sent at once: the app gets it in that order, one after another, however long each takes.
        func turn(_ first: Int, _ calls: [(String, String)]) {
            session.send(bytes: calls.enumerated().flatMap { index, call in
                Array(#"{"jsonrpc":"2.0","id":\#(first + index),"method":"tools/call","params":{"name":"browser_\#(call.0)","arguments":\#(call.1)}}"#.utf8) + [0x0A]
            })
        }
        func said(_ id: Int) -> (text: String, error: Bool) {
            let result = session.answer("\(id)")?["result"] as? [String: Any]
            return ((result?["content"] as? [[String: Any]])?.first?["text"] as? String ?? "", result?["isError"] as? Bool ?? false)
        }
        let took = Shared<[String]>([])
        @Sendable func note(_ request: BrowserRequest) { took.update { $0.append(request.arguments.ref ?? request.arguments.url ?? request.command.rawValue) } }
        app.respond { request in
            note(request)
            return .later(request.arguments.ref == "Ada" ? 0.3 : 0.01, .success(request.id, "did \(request.arguments.ref ?? "")"))
        }
        let names = ["Ada", "Bo", "Cy", "Di", "Ed", "Flo", "Gus", "Hal"]
        turn(9200, names.map { ("click", #"{"ref":"\#($0)"}"#) })
        check(await until { (9200 ..< 9208).allSatisfy { session.answer("\($0)") != nil } } && took.get() == names,
              "Eight clicks sent at once reach the app in the order they were written: \(took.get())")
        // Goose numbers the calls of a turn as they were written, and sends their lines in no certain order.
        _ = await call(9299, "browser_click", #"{"ref":"First"}"#)
        _ = await call(9300, "browser_click", #"{"ref":"First"}"#)
        took.set([])
        session.send(bytes: [6, 3, 1, 8, 2, 5, 4, 7].flatMap { index in
            Array(#"{"jsonrpc":"2.0","id":\#(9300 + index),"method":"tools/call","params":{"name":"browser_click","arguments":{"ref":"\#(names[index - 1])"}}}"#.utf8) + [0x0A]
        })
        check(await until { (9301 ..< 9309).allSatisfy { session.answer("\($0)") != nil } } && took.get() == names,
              "Lines that come mixed are done by their numbers: \(took.get())")
        _ = await call(9309, "browser_click", #"{"ref":"First"}"#)
        // Also when a step waits for the very number whose line is being read.
        var slipped: [[String]] = []
        for round in 0 ..< 50 {
            let base = 9310 + round * 3
            took.set([])
            session.send(bytes: [2, 1, 3].flatMap { index in
                Array(#"{"jsonrpc":"2.0","id":\#(base + index - 1),"method":"tools/call","params":{"name":"browser_click","arguments":{"ref":"\#(names[index - 1])"}}}"#.utf8) + [0x0A]
            })
            let through = await until { (base ..< base + 3).allSatisfy { session.answer("\($0)") != nil } }
            if !through || took.get() != Array(names.prefix(3)) { slipped.append(took.get()) }
        }
        check(slipped.isEmpty, "Round after round none slips past the one it waited for: \(slipped.count) of 50 did, \(slipped.first ?? [])")
        // A client that leaves numbers out is waited for a moment at first, and then no more.
        var waited: [Double] = []
        for number in stride(from: 9900, to: 9950, by: 10) {
            let begun = ContinuousClock.now
            _ = await call(number, "browser_click", #"{"ref":"Gap"}"#)
            waited.append((ContinuousClock.now - begun) / .milliseconds(1))
        }
        check(waited.allSatisfy { $0 < 400 } && took.get().filter { $0 == "Gap" }.count == 5, "Numbers left out hold nothing up for long: \(waited.map { Int($0) }) ms")
        do {
            // Claude Code, Codex and Mistral Vibe hand the calls of a turn over one at a time. How soon the next one comes tells the
            // turn; on a busy Mac this check itself may be too slow for that, so it tries until it was quick enough.
            app.respond { request in
                note(request)
                return .reply(request.arguments.ref == "Emial" ? .failure(request.id, .noElement, "Nothing on the page is called Emial.") : .success(request.id, "did \(request.command.rawValue)"))
            }
            func serial(_ first: Int, _ calls: [(String, String)], pause: Duration? = nil) async -> (steps: [String], answers: [String], longest: Double) {
                took.set([])
                var answers: [String] = [], longest = 0.0, last: ContinuousClock.Instant?
                for (index, call) in calls.enumerated() {
                    if let pause { try? await Task.sleep(for: pause) }
                    if let last { longest = max(longest, (ContinuousClock.now - last) / .milliseconds(1)) }
                    session.send(#"{"jsonrpc":"2.0","id":\#(first + index),"method":"tools/call","params":{"name":"\#(call.0)","arguments":\#(call.1)}}"#)
                    let end = ContinuousClock.now + .seconds(5)
                    while session.answer("\(first + index)") == nil, ContinuousClock.now < end { await Task.yield() }
                    last = .now
                    answers.append(session.answer("\(first + index)").map { "\($0)" } ?? "none")
                }
                return (took.get(), answers, longest)
            }
            var place = 10_000
            let single = [("browser_click", #"{"ref":"Ada"}"#), ("browser_fill", #"{"ref":"Emial","text":"a"}"#), ("browser_status", "{}"),
                       ("browser_click", #"{"ref":"Send"}"#), ("browser_text", "{}"), ("browser_press", #"{"key":"Enter"}"#)]
            var ran = await serial(place, single)
            for _ in 0 ..< 40 where ran.longest > 85 { place += 10; ran = await serial(place, single) }
            check(ran.steps == ["Ada", "Emial", "status", "text"] && ran.answers[3].contains("Not done: browser_fill") && ran.answers[5].contains("Not done: browser_fill"),
                  "One at a time too, a failed step leaves the rest of its turn undone, past what only reads: \(ran.steps), \(Int(ran.longest)) ms at most")
            // On a busy Mac, with a hook in between, the next one takes its time and is of the same turn all the same.
            let late = [("browser_fill", #"{"ref":"Emial","text":"a"}"#), ("browser_click", #"{"ref":"Send"}"#)]
            for _ in 0 ..< 40 {
                place += 10
                try await Task.sleep(for: .milliseconds(160))
                ran = await serial(place, late, pause: .milliseconds(66))
                if ran.longest < 92 { break }
            }
            check(ran.steps == ["Emial"] && ran.answers[1].contains("Not done: browser_fill"), "Nor is one that comes \(Int(ran.longest)) ms after the answer: \(ran.steps)")
            place += 10
            ran = await serial(place, [("browser_fill", #"{"ref":"Emial","text":"a"}"#), ("browser_click", #"{"ref":"Send"}"#)], pause: .milliseconds(160))
            check(ran.steps == ["Emial", "Send"], "In the next turn, after the model has read of it, the step is done: \(ran.steps)")
            place += 10
            let misread = [("browser_fill", #"{"ref":"Email","text":{"a":1}}"#), ("browser_click", #"{"ref":"Send"}"#)]
            try await Task.sleep(for: .milliseconds(160))
            ran = await serial(place, misread)
            for _ in 0 ..< 40 where ran.longest > 85 { place += 10; try await Task.sleep(for: .milliseconds(160)); ran = await serial(place, misread) }
            check(ran.steps.isEmpty && ran.answers[1].contains("Not done: browser_fill"), "A step with a wrong argument counts as one that failed: \(ran.steps) \(ran.answers)")
            // Side by side with one that is still at work, it doesn't end the waiting for that one.
            place += 10
            app.respond { request in
                note(request)
                return .later(request.command == .click ? 0.3 : 0.01, .success(request.id, "did \(request.command.rawValue)"))
            }
            try await Task.sleep(for: .milliseconds(160))
            took.set([])
            let first = place
            turn(first, [("click", #"{"ref":"Slow"}"#), ("fill", #"{"ref":"Email","text":{"a":1}}"#), ("text", "{}")])
            check(await until { (first ..< first + 3).allSatisfy { session.answer("\($0)") != nil } } && took.get() == ["Slow", "text"]
                  && (session.index(of: "\(first)") ?? .max) < (session.index(of: "\(first + 2)") ?? -1),
                  "What reads after a wrong argument waits for the step that is still at work: \(took.get())")
            app.respond { request in
                note(request)
                return .reply(request.arguments.ref == "Emial" ? .failure(request.id, .noElement, "Nothing on the page is called Emial.") : .success(request.id, "did \(request.command.rawValue)"))
            }
            // An agent beside this one waits for something. That holds up no new turn of this one's.
            place += 100
            app.respond { request in
                note(request)
                if request.command == .text { return .later(3, .success(request.id, "did text")) }
                return .reply(request.arguments.ref == "t1:e1" ? .failure(request.id, .noElement, "Nothing on the page is called Emial.") : .success(request.id, "did \(request.command.rawValue)"))
            }
            try await Task.sleep(for: .milliseconds(160))
            session.send(#"{"jsonrpc":"2.0","id":\#(place + 50),"method":"tools/call","params":{"name":"browser_text","arguments":{"tab":"t9"}}}"#)
            _ = await until { took.get().last == "text" }
            ran = await serial(place + 51, [("browser_fill", #"{"ref":"t1:e1","text":"a"}"#), ("browser_fill", #"{"ref":"t1:e2","text":"a"}"#)], pause: .milliseconds(200))
            check(ran.steps.suffix(2) == ["t1:e1", "t1:e2"] && session.answer("\(place + 50)") == nil, "A new turn's step is done while another agent's call is still on its way: \(ran.steps) \(ran.answers)")
            _ = await until { session.answer("\(place + 50)") != nil }
            app.respond { request in
                note(request)
                return .reply(request.arguments.ref == "Emial" ? .failure(request.id, .noElement, "Nothing on the page is called Emial.") : .success(request.id, "did \(request.command.rawValue)"))
            }
            place += 100
            let elsewhere = [("browser_click", #"{"ref":"t2:e4"}"#), ("browser_fill", #"{"ref":"Emial","text":"a"}"#), ("browser_click", #"{"ref":"t2:e5"}"#)]
            try await Task.sleep(for: .milliseconds(160))
            ran = await serial(place, elsewhere)
            for _ in 0 ..< 40 where ran.longest > 85 { place += 10; try await Task.sleep(for: .milliseconds(160)); ran = await serial(place, elsewhere) }
            check(ran.steps == ["t2:e4", "Emial", "t2:e5"], "What names another tab goes on: \(ran.steps)")
            try await Task.sleep(for: .milliseconds(160))
        }
        // One that fails stops those after it, a wait too. What only reads goes on, and so does the next turn.
        took.set([])
        app.respond { request in
            note(request)
            return .later(0.05, request.command == .fill ? .failure(request.id, .noElement, "Nothing on the page is called Emial.") : .success(request.id, "did \(request.command.rawValue)"))
        }
        turn(9210, [("fill", #"{"ref":"Emial","text":"a@b.c"}"#), ("click", #"{"ref":"Send"}"#), ("wait", #"{"text":"Thanks"}"#), ("text", "{}"), ("press", #"{"key":"Enter"}"#)])
        check(await until { (9210 ..< 9215).allSatisfy { session.answer("\($0)") != nil } } && took.get() == ["Emial", "text"],
              "After a step that failed the others of its turn are not sent, but what only reads is: \(took.get())")
        check(said(9210) == ("Nothing on the page is called Emial.", true) && said(9213) == ("did text", false)
              && [9211, 9212, 9214].allSatisfy { said($0).error && said($0).text.hasPrefix("Not done: browser_fill, sent before it in the same turn, failed.") },
              "Each says so, with the step that failed: \(said(9211).text)")
        try await Task.sleep(for: .milliseconds(160))
        let next = await call(9216, "browser_click", #"{"ref":"Send"}"#)
        check(next.isError == false && took.get().last == "Send", "A step the model sends after it has read the answer is done")
        // Another tab's steps wait for nobody and are stopped by nobody; a question about the browser itself never waits.
        took.set([])
        app.respond { request in
            note(request)
            return request.arguments.tab == "t1" ? .later(0.6, .failure(request.id, .failed, "No.")) : .reply(.success(request.id, "did \(request.command.rawValue)"))
        }
        turn(9220, [("click", #"{"ref":"One","tab":"t1"}"#), ("click", #"{"ref":"Two","tab":"t2"}"#), ("click", #"{"ref":"t2:e5"}"#), ("status", "{}"), ("tabs", #"{"action":"list"}"#), ("click", #"{"ref":"Three","tab":"t1"}"#)])
        check(await until { (9220 ..< 9226).allSatisfy { session.answer("\($0)") != nil } } && [9221, 9222, 9223, 9224].allSatisfy { !said($0).error } && said(9225).error
              && (session.index(of: "9222") ?? .max) < (session.index(of: "9220") ?? -1) && (session.index(of: "9223") ?? .max) < (session.index(of: "9220") ?? -1)
              && !took.get().contains("Three"),
              "Steps in another tab and questions about the browser are answered while a step in the first one still runs, and go on when it fails: \(took.get())")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }

        // A line longer than a message may be is one parse error, and the server goes on.
        session.send(String(repeating: "x", count: BrowserWire.lineLimit + 1000))
        session.send(#"{"jsonrpc":"2.0","id":34,"method":"ping"}"#)
        check(await until { session.answer("34") != nil }
              && session.messages().compactMap { $0 as? [String: Any] }.filter { $0["id"] is NSNull }.count == nulls.count + 1,
              "A line over the limit is answered as a parse error once, and the server goes on")
        check(session.messages().allSatisfy { message in
            let items = (message as? [Any]) ?? [message]
            return !items.isEmpty && items.allSatisfy { ($0 as? [String: Any])?["jsonrpc"] as? String == "2.0" }
        } && session.ended.get() == false, "Everything on standard output is a JSON-RPC message on a line of its own")

        // Standard input closing: what is still running is answered, then the server exits.
        app.respond { $0.command == .status ? .later(0.8, .success($0.id, "Still here")) : .reply(.success($0.id, "did \($0.command.rawValue)")) }
        session.send(#"{"jsonrpc":"2.0","id":35,"method":"tools/call","params":{"name":"browser_status","arguments":{}}}"#)
        session.send(bytes: Array(#"{"jsonrpc":"2.0","id":36,"method":"ping"}"#.utf8))
        check(await until { app.last?.command == .status && app.count > asked }, "The last call reaches the app")
        session.finish()
        check(await until { !session.process.isRunning && session.ended.get() }, "The server exits when standard input closes")
        check(session.process.terminationStatus == 0 && session.answer("35") != nil && session.answer("36") != nil,
              "A call still running and a last message without a line end are answered before the server exits with 0")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }

        // Three calls of one turn, the second of which fails, with their lines in every order. Where the numbers follow what the model
        // wrote, the first is done and the third is not, also when the second has failed before the first one's line is there.
        // Copilot CLI numbers them as it likes, so there each one is done.
        app.respond { request in
            note(request)
            return .reply(request.arguments.ref == "Nope" ? .failure(request.id, .noElement, "Nothing on the page is called Nope.") : .success(request.id, "did \(request.arguments.ref ?? "")"))
        }
        let orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]], refs = ["Ada", "Nope", "Cy"]
        for (client, keeps) in [("qwen-cli-mcp-client-shellstar-browser", true), ("copilot-cli", false), ("somebody-else", false)] {
            let other = try HelperSession(helper, ["--mcp", "--socket", socket], environment: base)
            defer { other.stop() }
            other.send(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"\#(client)","version":"1"}}}"#)
            check(await until { other.answer("0") != nil }, "\(client) is greeted")
            let told = (other.answer("0")?["result"] as? [String: Any])?["instructions"] as? String ?? ""
            check(told.contains("run in order") == keeps && told.contains("one at a time") == !keeps, "\(client) is told what holds for its calls: \(told.suffix(420).prefix(180))")
            var wrong: [String] = [], number = 1
            for (round, order) in (orders + orders).enumerated() {
                // The second time with a pause after each line, longer than a missing number is waited for.
                let slow = round >= orders.count
                took.set([])
                let first = number
                func line(_ index: Int) -> String { #"{"jsonrpc":"2.0","id":\#(first + index),"method":"tools/call","params":{"name":"browser_click","arguments":{"ref":"\#(refs[index])"}}}"# }
                if slow { for index in order { other.send(line(index)); try await Task.sleep(for: .milliseconds(40)) } }
                else { other.send(bytes: order.flatMap { Array(line($0).utf8) + [0x0A] }) }
                let all = await until { (first ..< first + 3).allSatisfy { other.answer("\($0)") != nil } }
                func undone(_ index: Int) -> Bool { "\(other.answer("\(first + index)") ?? [:])".contains("Not done") }
                // Slow lines may come more than a turn apart on a busy Mac: there the third may be done, the first never not.
                if !all || undone(0) || undone(1) || (keeps ? !slow && !undone(2) : undone(2)) { wrong.append("\(order)\(slow ? " slowly" : ""): \(took.get()), undone \([0, 1, 2].filter(undone))") }
                number += 3
                try await Task.sleep(for: .milliseconds(160))
            }
            check(wrong.isEmpty, keeps ? "\(client): the first is done and the third not, in whatever order their lines come: \(wrong)" : "\(client): no step is held back: \(wrong)")
        }
        // Without the app: the server still starts and lists its tools, and every call says where the browser works.
        let alone = try HelperSession(helper, ["--mcp"], environment: base.merging([BrowserWire.socketVariable: nowhere]) { $1 })
        defer { alone.stop() }
        alone.send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01","capabilities":{},"clientInfo":{"name":"codex-mcp-client","version":"1"}}}"#)
        alone.send(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}"#)
        alone.send(#"{"jsonrpc":"2.0","id":3,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#)
        alone.send(#"{"jsonrpc":"2.0","id":4,"method":"tools/list","params":null}"#)
        alone.send(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"browser_snapshot","arguments":{}}}"#)
        check(await until { alone.answer("5") != nil }, "The server without an app answers a call")
        func version(_ id: String) -> String? { (alone.answer(id)?["result"] as? [String: Any])?["protocolVersion"] as? String }
        let lonely = (alone.answer("5")?["result"] as? [String: Any])
        check(version("1") == "2025-06-18" && version("2") == "2024-11-05" && version("3") == "2025-11-25"
              && ((alone.answer("4")?["result"] as? [String: Any])?["tools"] as? [Any])?.count == BrowserTool.all.count
              && lonely?["isError"] as? Bool == true
              && ((lonely?["content"] as? [[String: Any]])?.first?["text"] as? String) == LinkSentence.unreachable
              && alone.errors.get().contains("nothing.sock"),
              "Without the app, initialize and tools/list work, an unknown protocol version gets 2025-06-18, and a call says the browser is not reachable")
        alone.finish()
        check(await until { !alone.process.isRunning } && alone.process.terminationStatus == 0, "The server without an app exits when its input closes")

        // Standard input and output that do not block: the server waits for input instead of taking it for the end,
        // and a reply larger than a pipe holds still arrives whole.
        let large = String(repeating: "Črna mapa 0123456789 ", count: 50_000)
        app.respond { .reply(.success($0.id, large)) }
        let loose = try HelperSession(helper, ["--mcp", "--socket", socket], environment: base, nonblocking: true)
        defer { loose.stop() }
        try await Task.sleep(for: .milliseconds(300))
        check(loose.process.isRunning, "With input that does not block, the server waits for the first message")
        loose.send(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"browser_text"}}"#)
        check(await until { loose.answer("1") != nil }, "The server with input and output that do not block answers")
        let whole = ((loose.answer("1")?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String
        check(whole == large && large.utf8.count > 1 << 20, "A reply of more than a megabyte arrives whole through output that does not block")
        loose.finish()
        check(await until { !loose.process.isRunning } && loose.process.terminationStatus == 0, "That server too exits when its input closes")
        app.respond { .reply(.success($0.id, "did \($0.command.rawValue)")) }
    }
}

/// The words the helper uses when the app is not there, as the spec has them.
fileprivate enum LinkSentence {
    static let unreachable = "Shellstar's browser is not reachable. It works in chats started from Shellstar's window."
}
