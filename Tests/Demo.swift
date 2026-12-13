// Opens the built app with example projects, models and chats, for screenshots.
//
// Everything lives in a temporary home folder and a stub server on a loopback port.
// The real oMLX, Claude Code and launcher settings are not read or changed. Close the
// window to clean up. Launching from this window fails on purpose: there is no oMLX CLI.
import Foundation
import Network

let fm = FileManager.default
guard CommandLine.arguments.count == 2 else {
    fputs("usage: Demo <Claude-oMLX app bundle>\n", stderr)
    exit(2)
}
let launcher = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Contents/MacOS/Launcher")
guard fm.isExecutableFile(atPath: launcher.path) else {
    fputs("Build the app first: ./build-app.sh\n", stderr)
    exit(1)
}

let large = "Qwen4-35B-A3B-oQ6e-mtp", small = "Qwen3.8-27B-oQ4e-mtp"
let models: [[String: Any]] = [
    ["id": large, "model_type": "llm", "loaded": true, "is_favorite": true, "max_context_window": 1048576],
    ["id": small, "model_type": "vlm", "loaded": false, "max_context_window": 262144],
    ["id": "Gemma-4-12B-oQ8e", "model_type": "llm", "loaded": false, "max_context_window": 131072],
    ["id": "Phi-5-mini-oQ4e", "model_type": "llm", "loaded": false, "max_context_window": 32768],
]
let projects = [("claude-omlx-launcher", 120), ("design-system", 2040), ("coffee-store", 7200), ("studio-site", 172800)]
// Title, minutes since the last turn, model, branch, tokens in the conversation.
let chats = [
    ("Fix the login redirect loop", 15, large, "main", 148000),
    ("Add dark mode to the settings page", 180, small, "dark-mode", 86000),
    ("Explain the build script", 1500, large, "main", 21500),
    ("Write tests for the model catalog", 4500, large, "tests", 143000),
    ("Rename the project picker state", 9000, small, "main", 301000),
]

func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) }
func write(_ text: String, _ url: URL) { try! Data(text.utf8).write(to: url) }

let scratch = fm.temporaryDirectory.appendingPathComponent("claude-omlx-demo-\(getpid())")
try! fm.createDirectory(at: scratch, withIntermediateDirectories: true)
// Claude Code names a project's chat folder after the real path, so resolve /var to /private/var first.
let home = URL(fileURLWithPath: String(cString: realpath(scratch.path, nil)))
defer { try? fm.removeItem(at: home) }
let config = home.appendingPathComponent(".config/omlx-claude-launcher")
try! fm.createDirectory(at: config, withIntermediateDirectories: true)
let now = Date()
let paths = projects.map { home.appendingPathComponent("Sites/" + $0.0).path }
for path in paths { try! fm.createDirectory(atPath: path, withIntermediateDirectories: true) }
write(zip(paths, projects).map { "\(Int(now.timeIntervalSince1970) - $1.1)\t\($0)\n" }.joined(), config.appendingPathComponent("recent-folders"))
write(paths[0] + "\n", config.appendingPathComponent("pinned-folders"))
try! json([paths[0]: large, paths[1]: small]).write(to: config.appendingPathComponent("project-models.json"))

let folder = String(paths[0].unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "-" })
let transcripts = home.appendingPathComponent(".claude/projects/" + folder)
try! fm.createDirectory(at: transcripts, withIntermediateDirectories: true)
for (index, chat) in chats.enumerated() {
    let file = transcripts.appendingPathComponent(String(format: "%08d-0000-4000-8000-000000000000.jsonl", index + 1))
    let records: [[String: Any]] = [
        ["type": "user", "entrypoint": "cli", "promptSource": "typed", "isSidechain": false, "gitBranch": chat.3,
         "message": ["role": "user", "content": chat.0]],
        ["type": "assistant", "isSidechain": false, "gitBranch": chat.3,
         "message": ["model": chat.2, "usage": ["input_tokens": 0, "cache_read_input_tokens": chat.4, "output_tokens": 0]]],
        ["type": "ai-title", "aiTitle": chat.0],
    ]
    try! records.map { json($0) + Data("\n".utf8) }.reduce(Data(), +).write(to: file)
    try! fm.setAttributes([.modificationDate: now.addingTimeInterval(Double(-chat.1 * 60))], ofItemAtPath: file.path)
}

// A stand-in for oMLX that answers the two requests the window makes.
let parameters = NWParameters.tcp
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener = try! NWListener(using: parameters)
let ready = DispatchSemaphore(value: 0)
listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
// Encoded here, so that the listener's queue is handed finished bytes and nothing it would have to share.
let routes = ["/health": json(["status": "healthy", "default_model": large]), "/v1/models/status": json(["models": models])]
listener.newConnectionHandler = { [routes] connection in
    connection.start(queue: .global())
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
        let path = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? ""
        let body = routes[path] ?? Data("{}".utf8)
        let head = "HTTP/1.1 \(routes[path] == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
listener.start(queue: .global())
ready.wait()
let settings = home.appendingPathComponent("omlx-settings.json")
try! json(["server": ["host": "127.0.0.1", "port": Int(listener.port!.rawValue)]]).write(to: settings)

var environment = ProcessInfo.processInfo.environment
environment["HOME"] = home.path
environment["OCL_CONFIG_DIR"] = config.path
environment["OCL_OMLX_SETTINGS"] = settings.path
environment["OCL_OMLX_CLI"] = "/usr/bin/false"
environment["CLAUDE_CONFIG_DIR"] = nil
environment["OMLX_BASE_PATH"] = nil
let app = Process()
app.executableURL = launcher
app.arguments = ["--window"]
app.environment = environment
try! app.run()
// Stopping the demo closes its window too.
signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
let stops = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { app.terminate() }
    source.resume()
    return source
}
print("Demo window open (pid \(app.processIdentifier)). Close it to finish.")
fflush(stdout)
app.waitUntilExit()
withExtendedLifetime(stops) {}
listener.cancel()
