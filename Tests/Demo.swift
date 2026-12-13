// Opens the built app with example projects, models and chats, for screenshots.
//
// Everything lives in a temporary home folder and a stub server on a loopback port.
// The real oMLX, Claude Code and launcher settings are not read or changed. Close the
// window to clean up. Launching from this window fails on purpose: there is no oMLX CLI.
//
// The stub loads and unloads its models after a short wait and counts their memory against a
// limit of 48 GB. While the largest model is loaded it reports one request in progress, so
// unloading then asks first. One model is larger than the limit and is refused.
import Foundation
import Network
import SQLite3
import Synchronization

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
let gigabyte = 1 << 30
/// One model of the stand-in server: what it is, the memory it takes, and its usual tokens a second.
struct Demo: Sendable {
    let id, type: String
    let context, size: Int
    var favorite = false
    var speed = 0.0
}
let models = [
    Demo(id: large, type: "llm", context: 1048576, size: 23 * gigabyte, favorite: true, speed: 42),
    Demo(id: small, type: "vlm", context: 262144, size: 16 * gigabyte, speed: 61),
    Demo(id: "Gemma-4-12B-oQ8e", type: "llm", context: 131072, size: 12 * gigabyte, speed: 88),
    Demo(id: "Qwen4-110B-A8B-oQ4e", type: "llm", context: 1048576, size: 61 * gigabyte),
    Demo(id: "Phi-5-mini-oQ4e", type: "llm", context: 32768, size: 3 * gigabyte),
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

// Also called by the stand-in server, on its own queue.
@Sendable func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) }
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

// Two of the projects are git repositories. git only needs these three entries to take them for one.
for (path, branch, files) in [(paths[0], "main", ["README.md", "build-app.sh"]), (paths[1], "feature/tokens", [])] {
    for name in ["objects", "refs/heads"] { try! fm.createDirectory(atPath: path + "/.git/" + name, withIntermediateDirectories: true) }
    write("ref: refs/heads/\(branch)\n", URL(fileURLWithPath: path + "/.git/HEAD"))
    for name in files { write("\n", URL(fileURLWithPath: path + "/" + name)) }
}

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

// A stand-in for oMLX. It answers what the window asks: the health check, the model list with its
// memory figures, the requests in progress, and loading and unloading a model.
final class Stub: Sendable {
    static let ceiling = 48 * gigabyte
    /// Seconds a gigabyte takes to load. The real server measures this; here it also sets the wait.
    static let pace = 0.5
    /// Loaded models, oldest first, and the models on their way in with the time each began.
    let state = Mutex<(loaded: [String], loading: [String: Double])>(([large], [:]))
    let models: [Demo]
    init(_ models: [Demo]) { self.models = models }
    /// oMLX stamps a load with Python's monotonic clock, which on macOS counts from the start of the Mac.
    static var clock: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
    static func gigabytes(_ bytes: Int) -> String { String(format: "%.2fGB", Double(bytes) / Double(gigabyte)) }

    func status() -> [String: Any] {
        let (loaded, loading) = state.withLock { $0 }
        return ["final_ceiling": Stub.ceiling, "load_seconds_per_gb_estimate": Stub.pace,
                "current_model_memory": models.filter { loaded.contains($0.id) }.reduce(0) { $0 + $1.size + gigabyte },
                "models": models.map { model -> [String: Any] in
                    var entry: [String: Any] = ["id": model.id, "model_type": model.type, "max_context_window": model.context,
                        "loaded": loaded.contains(model.id), "is_loading": loading[model.id] != nil,
                        "is_favorite": model.favorite, "estimated_size": model.size]
                    // A loaded model takes a little more than was expected of it.
                    if loaded.contains(model.id) { entry["actual_size"] = model.size + gigabyte }
                    if let began = loading[model.id] { entry["loading_started_at"] = began }
                    return entry
                }]
    }
    /// The answer to one request, and how long to hold it back.
    func answer(_ method: String, _ path: String) -> (code: Int, body: Any, wait: Double) {
        func refuse(_ code: Int, _ detail: String) -> (Int, Any, Double) { (code, ["detail": detail], 0.2) }
        switch (method, path) {
        case ("GET", "/health"): return (200, ["status": "healthy", "default_model": large], 0)
        case ("GET", "/v1/models/status"): return (200, status(), 0)
        case ("GET", "/api/status"):
            let busy = state.withLock { $0.loaded.contains(large) }
            return (200, ["status": "ok", "active_requests": busy ? 1 : 0, "waiting_requests": 0], 0.2)
        default: break
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard method == "POST", parts.count == 5, parts[1] == "v1", parts[2] == "models", ["load", "unload"].contains(parts[4]),
              let id = parts[3].removingPercentEncoding else { return refuse(404, "Not Found") }
        guard let model = models.first(where: { $0.id == id }) else { return refuse(404, "Model not found: \(id)") }
        return state.withLock { state in
            if state.loading[id] != nil { return refuse(409, "Model '\(id)' is still loading") }
            if parts[4] == "unload" {
                guard state.loaded.contains(id) else { return refuse(400, "Model not loaded: \(id)") }
                return (200, ["status": "ok", "model_id": id], 0.8)
            }
            if state.loaded.contains(id) { return (200, ["status": "ok", "model_id": id, "message": "Already loaded: \(id)"], 0.2) }
            guard model.size <= Stub.ceiling else {
                return refuse(507, "Model '\(id)' (\(Stub.gigabytes(model.size))) does not fit under the memory "
                    + "ceiling (\(Stub.gigabytes(Stub.ceiling))).")
            }
            state.loading[id] = Stub.clock
            return (200, ["status": "ok", "model_id": id], Double(model.size) / Double(gigabyte) * Stub.pace)
        }
    }
    /// What a load or an unload leaves behind, once its wait is over.
    func finish(_ path: String) {
        guard let id = path.split(separator: "/").dropFirst(2).first.flatMap({ String($0).removingPercentEncoding }),
              let model = models.first(where: { $0.id == id }) else { return }
        state.withLock { state in
            if path.hasSuffix("/unload") { state.loaded.removeAll { $0 == id } }
            guard state.loading.removeValue(forKey: id) != nil else { return }
            // Like oMLX, make room by unloading the models that were loaded first.
            func used() -> Int { models.filter { state.loaded.contains($0.id) }.reduce(0) { $0 + $1.size + gigabyte } }
            while !state.loaded.isEmpty && used() + model.size + gigabyte > Stub.ceiling { state.loaded.removeFirst() }
            state.loaded.append(id)
        }
    }
}
let stub = Stub(models)
let parameters = NWParameters.tcp
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener = try! NWListener(using: parameters)
let ready = DispatchSemaphore(value: 0)
listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
listener.newConnectionHandler = { [stub] connection in
    connection.start(queue: .global())
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
        let request = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").prefix(2).map(String.init)
        let (method, path) = (request.first ?? "", request.last ?? "")
        let (code, body, wait) = stub.answer(method, path)
        // Encoded here, so that the wait is handed finished bytes and nothing it would have to share.
        let payload = json(body)
        let head = "HTTP/1.1 \(code) \(code == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
        DispatchQueue.global().asyncAfter(deadline: .now() + wait) {
            if code == 200 && method == "POST" { stub.finish(path) }
            connection.send(content: Data(head.utf8) + payload, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
listener.start(queue: .global())
ready.wait()
let settings = home.appendingPathComponent("omlx-settings.json")
try! json(["server": ["host": "127.0.0.1", "port": Int(listener.port!.rawValue)]]).write(to: settings)

// A usage history like the one oMLX keeps beside its settings: an hour of work for each model with a speed.
var history: OpaquePointer?
let hour = Int(now.timeIntervalSince1970) / 3600 * 3600
let rows = models.filter { $0.speed > 0 }.map {
    "INSERT INTO model_usage_hourly VALUES (\(hour - 3600), '\($0.id)', 12, 180000, \(Int($0.speed * 600)), 150000, 40, 600, 640, 12);"
}
precondition(sqlite3_open(home.appendingPathComponent("usage.sqlite3").path, &history) == SQLITE_OK && sqlite3_exec(history, """
    CREATE TABLE model_usage_hourly (timestamp_hour INTEGER NOT NULL, model_id TEXT NOT NULL, requests INTEGER NOT NULL,
        prompt_tokens INTEGER NOT NULL, completion_tokens INTEGER NOT NULL, cached_tokens INTEGER NOT NULL,
        prefill_seconds REAL NOT NULL, generation_seconds REAL NOT NULL, request_seconds REAL NOT NULL,
        timed_requests INTEGER NOT NULL, PRIMARY KEY (timestamp_hour, model_id));
    """ + rows.joined(), nil, nil, nil) == SQLITE_OK, "The demo's usage history could not be written")
sqlite3_close(history)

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
