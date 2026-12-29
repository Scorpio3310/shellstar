// Opens the built app with example projects, models and chats, for screenshots.
//
// Everything lives in a temporary home folder and a stub server on a loopback port.
// The real oMLX, Claude Code and launcher settings are not read or changed. Close the
// window to clean up.
//
// This program is also the demo's omlx-cli: the window and the launcher script run it with
// `start`, `launch list` and `launch <harness> --model <id> [-- <the harness's own arguments>]`.
// A launch opens a pretend chat, written at the end of this file. It asks of the terminal what a
// chat in Claude Code asks, and every answer in it is the same canned text. In the place of
// another harness it keeps none of Claude Code's records and does not say what it is doing: when
// it wants the person it rings the bell, as those harnesses do.
//
// SHELLSTAR_DEMO_CHAT names a program to run in the pretend chat's place (Tests/bench.sh measures the
// terminal that way), and Tests/harness.sh with SHELLSTAR_DEMO_REAL starts the real harnesses there.
//
// The harnesses' own programs are pretended too: each says which version it is, and its update
// command waits a little and is then the newest. The stub also stands in for the npm registry, so
// the demo shows a newer Claude Code without running the real one or asking anything outside this
// Mac. With SHELLSTAR_DEMO_REAL the real programs and the real registry are used.
//
// The stub loads and unloads its models after a short wait and counts their memory against a
// limit of 48 GB. Check Setup's test of tool calls gets a call of the test tool back, in each API. While the largest model is loaded it reports one request in progress, so
// unloading then asks first. One model is larger than the limit and is refused.
//
// The stub also stands in for GitHub's list of releases, with a newer Shellstar, so that
// Shellstar › Check for Updates… has something to show; the daily check is off, and a disk image
// is never there to download. A second stand-in answers as Ollama, with a few models, and one
// project runs on it. The Harness Benchmark's history holds one finished result, made up here.
//
// SHELLSTAR_DEMO_VERSION and SHELLSTAR_DEMO_NOTES, a version and a file, take the place of the newer Shellstar and of what is new in it.
//
// SHELLSTAR_DEMO_FIRST_START set to anything opens the window as on a first start: no projects yet.
// SHELLSTAR_DEMO_TIDY set to anything makes the pretend chats read like real ones, for the README's pictures. The
// second turn of the design-system chat then goes online, for the Network picture: it reads a page of the W3C's and
// runs npm and git, through the chat's proxy.
import CryptoKit
import Foundation
import Network
import SQLite3
import Synchronization

let fm = FileManager.default
let arguments = Array(CommandLine.arguments.dropFirst())
if let first = arguments.first, ["start", "launch"].contains(first) { standIn(arguments) }
guard arguments.count == 1 else {
    fputs("usage: Demo <Shellstar app bundle>\n", stderr)
    exit(2)
}
let launcher = URL(fileURLWithPath: arguments[0]).appendingPathComponent("Contents/MacOS/Launcher")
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
let projects = [("shellstar", 120), ("design-system", 2040), ("coffee-store", 7200), ("studio-site", 172800)]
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

let scratch = fm.temporaryDirectory.appendingPathComponent("shellstar-demo-\(getpid())")
try! fm.createDirectory(at: scratch, withIntermediateDirectories: true)
// Claude Code names a project's chat folder after the real path, so resolve /var to /private/var first.
let home = URL(fileURLWithPath: String(cString: realpath(scratch.path, nil)))
defer { try? fm.removeItem(at: home) }
let config = home.appendingPathComponent(".config/shellstar")
try! fm.createDirectory(at: config, withIntermediateDirectories: true)
let now = Date()
let paths = projects.map { home.appendingPathComponent("Sites/" + $0.0).path }
for path in paths { try! fm.createDirectory(atPath: path, withIntermediateDirectories: true) }
let firstStart = !(ProcessInfo.processInfo.environment["SHELLSTAR_DEMO_FIRST_START"] ?? "").isEmpty
if !firstStart {
    write(zip(paths, projects).map { "\(Int(now.timeIntervalSince1970) - $1.1)\t\($0)\n" }.joined(), config.appendingPathComponent("recent-folders"))
    write(paths[0] + "\n", config.appendingPathComponent("pinned-folders"))
    try! json([paths[0]: large, paths[1]: small]).write(to: config.appendingPathComponent("project-models.json"))
    // The coffee shop runs on Ollama, with a model of Ollama's.
    try! json([paths[2]: "ollama"]).write(to: config.appendingPathComponent("project-engines.json"))
    try! json([paths[2]: OllamaStub.models[0].name]).write(to: config.appendingPathComponent("project-models-ollama.json"))
    // The update check asks only when asked: Shellstar › Check for Updates… On a first start the welcome screen shows the switch.
    write("off\n", config.appendingPathComponent("app-updates"))
    let results = config.appendingPathComponent("benchmark/results")
    try! fm.createDirectory(at: results, withIntermediateDirectories: true)
    let result = benchmark()
    try! JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        .write(to: results.appendingPathComponent("\(result["id"]!).json"))
}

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
    /// Loaded models, oldest first, and the models on their way in with the time each began. A second model is
    /// loaded beside the chats' one, so that a chat that runs out of memory has another model to unload.
    let state = Mutex<(loaded: [String], loading: [String: Double])>((["Gemma-4-12B-oQ8e", large], [:]))
    let models: [Demo]
    /// The port it listens on, for the addresses in its list of releases.
    let port = Mutex<UInt16>(0)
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
        case ("GET", _) where path.hasPrefix("/-/package/") && path.hasSuffix("/dist-tags"):
            // In place of the npm registry: the newest version of a harness's package.
            let package = String(path.dropFirst("/-/package/".count).dropLast("/dist-tags".count))
            guard let known = Listed.programs.first(where: { $0.package == package }) else { return refuse(404, "Not Found") }
            return (200, ["latest": known.newest], 0.1)
        case ("GET", _) where path.hasPrefix("/releases"):
            // In place of GitHub's list of releases: one newer than the app. Its disk image is not here.
            let version = Stub.newer, port = port.withLock { $0 }
            return (200, [["tag_name": "v" + version, "name": "Shellstar " + version, "draft": false, "prerelease": false,
                           "html_url": "https://github.com/Scorpio3310/shellstar/releases/tag/v" + version,
                           "body": Stub.notes,
                           "assets": [["name": "Shellstar-\(version).dmg", "size": 14_680_064,
                                       "browser_download_url": "http://127.0.0.1:\(port)/Shellstar-\(version).dmg"]]]], 0.2)
        case ("GET", _) where path.hasPrefix("/Shellstar-"):
            // The window shows a download at work for a while, which Cancel ends, and then that there is none.
            return (404, ["detail": "Not Found"], 25)
        // Check Setup's test of tool calls, in each of the three APIs: the model calls the test tool, as a model whose
        // calls oMLX reads does. No other request reaches these.
        case ("POST", "/v1/messages"):
            return (200, ["id": "msg_demo", "type": "message", "role": "assistant", "model": large, "stop_reason": "tool_use",
                          "content": [["type": "tool_use", "id": "toolu_demo_check", "name": "shellstar_check", "input": ["word": "ready"]]]], 1.2)
        case ("POST", "/v1/responses"):
            return (200, ["id": "resp_demo", "object": "response", "status": "completed", "model": large,
                          "output": [["type": "function_call", "call_id": "call_demo_check", "name": "shellstar_check",
                                      "arguments": #"{"word":"ready"}"#]]], 1.2)
        case ("POST", "/v1/chat/completions"):
            return (200, ["id": "chatcmpl-demo", "object": "chat.completion", "model": large,
                          "choices": [["index": 0, "finish_reason": "tool_calls",
                                       "message": ["role": "assistant", "content": NSNull(),
                                                   "tool_calls": [["id": "call_demo_check", "type": "function",
                                                                   "function": ["name": "shellstar_check", "arguments": #"{"word":"ready"}"#]]]]]]], 1.2)
        case ("GET", "/admin/api/activity"):
            // What oMLX keeps for its live displays. The largest model is at work while it is loaded:
            // it writes at a speed that wanders, and every twenty seconds it reads a prompt for four.
            let (loaded, loading) = state.withLock { $0 }
            let time = Stub.clock, reading = time.truncatingRemainder(dividingBy: 20) < 4
            return (200, ["active_models": ["models": models.filter { loaded.contains($0.id) || loading[$0.id] != nil }.map { model -> [String: Any] in
                let busy = model.id == large && loaded.contains(large)
                return ["id": model.id, "is_loading": loading[model.id] != nil, "active_requests": busy ? 1 : 0, "waiting_requests": 0,
                        "prefilling": busy && reading ? [["request_id": "demo", "processed": 9000, "total": 24000,
                                                           "speed": (750 + 60 * sin(time)).rounded(), "phase": "prefill"]] : [],
                        "generating": busy && !reading ? [["request_id": "demo", "generated_tokens": 512,
                                                            "tokens_per_second": ((42 + 5 * sin(time / 2)) * 10).rounded() / 10]] : []]
            }]], 0)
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
    /// The notes of the newer release, as GitHub hands over what was written for it.
    /// The version it offers: the next one after the app's, or SHELLSTAR_DEMO_VERSION's.
    static let newer: String = {
        if let named = ProcessInfo.processInfo.environment["SHELLSTAR_DEMO_VERSION"], !named.isEmpty { return named }
        let info = NSDictionary(contentsOf: launcher.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist"))
        let numbers = (info?["CFBundleShortVersionString"] as? String ?? "").split(separator: "-")[...].first?.split(separator: ".").compactMap { Int($0) } ?? []
        return numbers.count == 3 ? "\(numbers[0]).\(numbers[1]).\(numbers[2] + 1)" : "99.0.0"
    }()
    /// What that says is new, or the text of the file that SHELLSTAR_DEMO_NOTES names. The rows' icons are after the picture's `#`.
    static let notes: String = ProcessInfo.processInfo.environment["SHELLSTAR_DEMO_NOTES"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? """
        ![The next version of Shellstar.](https://example.com/next.png#checklist,scope,hare)

        ### New

        - **The benchmark remembers what you chose.** The harnesses and tasks of the last run are chosen when you open it again.
        - **Point at Element gives the keyboard back.** After Esc you write on in the chat, where you were.
        - **A quicker start,** also with many projects in the list.

        ### Mended

        - **A chat that stopped by itself keeps its reason** when the window comes back from the menu bar.
        - The branch in the header is the one the chat works on.
        """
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
/// A stand-in for Ollama, at an address of its own on this Mac: its version, its models with the context window
/// each was trained for, the one that is loaded, and loading and unloading through an empty request.
final class OllamaStub: Sendable {
    static let models: [(name: String, family: String, context: Int, size: Int, abilities: [String])] = [
        ("qwen3-coder:30b", "qwen3moe", 262144, 18_556_700_000, ["completion", "tools"]),
        ("gpt-oss:20b", "gptoss", 131072, 13_780_000_000, ["completion", "tools", "thinking"]),
        ("gemma4:12b", "gemma4", 131072, 8_120_000_000, ["completion", "vision"]),
        ("nomic-embed-text", "nomic-bert", 2048, 274_302_450, ["embedding"]),
    ]
    /// The loaded models, with the context window the server gave each: Shellstar starts Ollama at 64K.
    let loaded = Mutex<[String: Int]>([models[0].name: 65536])

    func answer(_ method: String, _ path: String, _ body: Data) -> (code: Int, body: Any) {
        switch (method, path) {
        case ("GET", "/api/version"): return (200, ["version": "0.13.5"])
        case ("GET", "/api/tags"):
            return (200, ["models": Self.models.map { ["name": $0.name, "model": $0.name, "size": $0.size, "capabilities": $0.abilities,
                                                       "details": ["family": $0.family, "context_length": $0.context]] as [String: Any] }])
        case ("GET", "/api/ps"):
            let loaded = loaded.withLock { $0 }
            return (200, ["models": Self.models.filter { loaded[$0.name] != nil }.map {
                ["name": $0.name, "model": $0.name, "size": $0.size * 115 / 100, "context_length": loaded[$0.name]!] as [String: Any]
            }])
        case ("POST", "/api/generate"):
            let asked = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            guard let name = asked?["model"] as? String, Self.models.contains(where: { $0.name == name }) else {
                return (404, ["error": "model not found"])
            }
            let keep = (asked?["keep_alive"] as? NSNumber)?.intValue ?? 1
            loaded.withLock { $0[name] = keep == 0 ? nil : 65536 }
            return (200, ["model": name, "response": "", "done": true])
        default: return (404, ["error": "not found"])
        }
    }
}

/// A stand-in server on a loopback port. `respond` gets the method, the path and the body of a request, and gives the
/// status, the reply, how long to hold it back, and what to do once that wait is over.
func serve(_ respond: @escaping @Sendable (String, String, Data) -> (code: Int, payload: Data, wait: Double, then: @Sendable () -> Void)) -> NWListener {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try! NWListener(using: parameters)
    let ready = DispatchSemaphore(value: 0)
    listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
    listener.newConnectionHandler = { connection in
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
            let bytes = data ?? Data()
            let request = String(decoding: bytes, as: UTF8.self).split(separator: " ").prefix(2).map(String.init)
            // The body, when it came with the head: the stand-ins' requests are small enough for that.
            let body = bytes.range(of: Data("\r\n\r\n".utf8)).map { Data(bytes[$0.upperBound...]) } ?? Data()
            let (code, payload, wait, then) = respond(request.first ?? "", request.last ?? "", body)
            let head = "HTTP/1.1 \(code) \(code == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\n"
                + "Content-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
            DispatchQueue.global().asyncAfter(deadline: .now() + wait) {
                then()
                connection.send(content: Data(head.utf8) + payload, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
    listener.start(queue: .global())
    ready.wait()
    return listener
}

let stub = Stub(models)
let listener = serve { (method: String, path: String, _: Data) -> (code: Int, payload: Data, wait: Double, then: @Sendable () -> Void) in
    let (code, body, wait) = stub.answer(method, path)
    let finishes = code == 200 && method == "POST"
    let then: @Sendable () -> Void = { if finishes { stub.finish(path) } }
    // Encoded here, so that the wait is handed finished bytes and nothing it would have to share.
    return (code, json(body), wait, then)
}
stub.port.withLock { $0 = listener.port!.rawValue }
let ollama = OllamaStub()
let ollamaListener = serve { (method: String, path: String, body: Data) -> (code: Int, payload: Data, wait: Double, then: @Sendable () -> Void) in
    let (code, reply) = ollama.answer(method, path, body)
    return (code, json(reply), 0.1, {})
}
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
if !Listed.real {
    // Pretend programs for the harnesses that are "installed", first on the PATH of every shell that
    // starts in this home. The window asks them for their version and runs their update command.
    let bin = home.appendingPathComponent("bin")
    try! fm.createDirectory(at: bin, withIntermediateDirectories: true)
    for program in Listed.programs where Listed.harnesses.contains(where: { $0.0 == program.name && $0.2 }) {
        let file = bin.appendingPathComponent(program.name)
        write("""
            #!/bin/sh
            # The demo's stand-in for \(program.title). It knows its version and how to update, and nothing else.
            kept="$HOME/.demo-version-\(program.name)"
            now=$(cat "$kept" 2>/dev/null || echo \(program.version))
            case "$1" in
            --version) echo "\(program.says.replacingOccurrences(of: "%", with: "$now"))" ;;
            update|upgrade)
                echo "Current version: $now"
                echo "Checking for updates..."
                sleep 2
                if [ "$now" = "\(program.newest)" ]; then echo "\(program.title) is up to date ($now)"; exit 0; fi
                echo "Installing \(program.newest)..."
                sleep 3
                echo \(program.newest) > "$kept"
                echo "Successfully updated from $now to version \(program.newest)" ;;
            *)  # A chat in the network's sandbox is started by the app's helper and not by omlx-cli: the pretend chat runs there too.
                [ -z "$SHELLSTAR_DOOR" ] || exec "\(Bundle.main.executablePath!)" launch \(program.name) --model "${ANTHROPIC_MODEL:-demo}" -- "$@"
                echo "This is the demo's stand-in for \(program.title)."; exit 64 ;;
            esac

            """, file)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    let first = "export PATH=\"$HOME/bin:$PATH\"\n"
    write(first, home.appendingPathComponent(".zshrc"))
    write(first, home.appendingPathComponent(".bash_profile"))
    try! fm.createDirectory(at: home.appendingPathComponent(".config/fish"), withIntermediateDirectories: true)
    write("set -gx PATH $HOME/bin $PATH\n", home.appendingPathComponent(".config/fish/config.fish"))
    // The stub answers for the registry. Nothing outside this Mac is asked.
    environment["SHELLSTAR_HARNESS_REGISTRY"] = "http://127.0.0.1:\(listener.port!.rawValue)"
}
environment["SHELLSTAR_CONFIG_DIR"] = config.path
// Its settings folder is new each time, and the First Steps aren't what it shows. SHELLSTAR_FIRST_STEPS=1 has them.
if (environment["SHELLSTAR_FIRST_STEPS"] ?? "").isEmpty { environment["SHELLSTAR_FIRST_STEPS"] = "0" }
environment["SHELLSTAR_OMLX_SETTINGS"] = settings.path
environment["SHELLSTAR_OLLAMA_URL"] = "http://127.0.0.1:\(ollamaListener.port!.rawValue)"
// The list of releases is the stub's, so the app never asks GitHub. The app is signed for this Mac alone, and would
// offer only Download; with this it shows Install and Relaunch, as a release does. There is no disk image to install.
environment["SHELLSTAR_UPDATE_FEED"] = "http://127.0.0.1:\(listener.port!.rawValue)/releases"
environment["SHELLSTAR_UPDATE_TRUST"] = "adhoc"
// Wherever this program was copied to, that is where the window finds its omlx-cli.
environment["SHELLSTAR_OMLX_CLI"] = Bundle.main.executablePath
environment["CLAUDE_CONFIG_DIR"] = nil
// The pretend chat keeps the records Claude Code would keep, in this throwaway home and nowhere else.
environment["SHELLSTAR_DEMO_RECORDS"] = home.appendingPathComponent(".claude").path
environment["OMLX_BASE_PATH"] = nil
let app = Process()
app.executableURL = launcher
app.arguments = ["--window"]
app.environment = environment
// The window reads nothing from the terminal that the demo was started in.
app.standardInput = FileHandle.nullDevice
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
ollamaListener.cancel()

// MARK: - A benchmark's result

/// A finished Harness Benchmark, in the form the app saves one: four harnesses on the largest model, the Work suite's
/// Standard tier of eleven tasks, three repeats. The figures are made up, and the same at every start.
func benchmark() -> [String: Any] {
    let format = ISO8601DateFormatter()
    format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let started = now.addingTimeInterval(-26 * 3600)
    // Each task: the seconds a run of it takes at an even pace, and the project's own tests that a harness runs.
    let tasks: [(id: String, seconds: Double, tests: String)] = [
        ("ts-ledger-yen", 180, "npm test"), ("py-stockroom-red-ci", 300, "python3 -m unittest"),
        ("py-stockroom-group-by", 200, "python3 -m unittest"), ("py-stockroom-transfer-drift", 420, "python3 -m unittest"),
        ("py-log-triage", 170, "python3 -m unittest"), ("js-big-file-edit", 140, "npm test"),
        ("py-rename-wide", 210, "python3 -m unittest"), ("ts-ledger-cursor-pages", 340, "npm test"),
        ("sh-pipeline", 130, "python3 check.py"), ("ts-ledger-webhook-delivery", 520, "npm test"),
        ("py-stockroom-import-speed", 480, "python3 -m unittest"),
    ]
    // Each harness: its version, its warm-up (seconds, prompt tokens), how many of three runs of each task passed,
    // and its pace: seconds a run takes, prompt tokens a request, requests a task, malformed calls in all.
    let harnesses: [(id: String, name: String, version: String, cold: Double, prompt: Int, passes: [Int], pace: Double, context: Int, requests: Int, invalid: Int)] = [
        ("claude", "Claude Code", "2.1.332", 11.8, 21_300, [3, 3, 3, 1, 3, 2, 3, 3, 3, 1, 0], 1.0, 31_000, 14, 1),
        ("codex", "Codex", "0.177.4", 4.1, 9_800, [3, 2, 3, 2, 2, 1, 3, 2, 3, 0, 1], 1.15, 15_000, 16, 2),
        ("opencode", "OpenCode", "1.19.6", 6.4, 10_900, [3, 2, 2, 0, 2, 0, 2, 2, 3, 0, 0], 1.25, 17_500, 17, 4),
        ("pi", "Pi", "1.10.0", 2.9, 2_400, [3, 3, 2, 0, 1, 0, 3, 1, 2, 0, 0], 0.8, 8_200, 12, 2),
    ]
    var runs: [[String: Any]] = [], order = 0
    for (place, task) in tasks.enumerated() {
        // The hidden tests come in two groups: what the task asks for, and what worked before.
        let target = 4 + place % 4, keep = 12 + place * 2
        for round in 1 ... 3 {
            // The order of the harnesses turns one step for each task and each repeat, as the app's does.
            let turned = (0 ..< harnesses.count).map { harnesses[($0 + place + round) % harnesses.count] }
            for harness in turned {
                order += 1
                let passed = round <= harness.passes[place]
                let timedOut = !passed && task.id == "ts-ledger-webhook-delivery" && harness.id == "opencode" && round == 2
                // A failed run did some of what was asked, and now and then broke something that worked before.
                let solved = passed ? target : timedOut ? 0 : order % 3
                let broke = passed || timedOut || order % 7 != 0 ? 0 : 2
                let wall = (task.seconds * harness.pace * (1 + 0.07 * Double(round - 2)) * (passed ? 1 : 1.6)).rounded()
                let requests = harness.requests + place % 3 + (passed ? 0 : 6)
                let prompt = harness.context * requests, completion = 260 * requests + 900
                // Pi runs the project's tests only now and then.
                let testRuns = harness.id == "pi" && !passed ? 0 : passed ? 2 : 1
                runs.append([
                    "task": task.id, "harness": harness.id, "repeat": round, "order": order, "model": large,
                    "outcome": passed ? "passed" : timedOut ? "timeout" : "failed",
                    "verdict": ["passed": passed, "tests": solved + keep - broke, "total": target + keep, "editedTests": false, "seconds": 2.1,
                                "timedOut": timedOut, "resolution": passed ? "full" : solved > 0 && broke == 0 ? "partial" : "no",
                                "groups": [["name": "target", "tests": solved, "total": target], ["name": "keep", "tests": keep - broke, "total": keep]]],
                    "regression": broke,
                    "testUse": testRuns == 0 ? ["runs": 0, "doneWhileRed": false] : ["runs": testRuns, "endedGreen": passed, "doneWhileRed": false],
                    "wall": timedOut ? 1800.0 : wall, "firstReply": (harness.cold * 0.4 * 10).rounded() / 10,
                    "server": ["requests": requests, "prompt": prompt, "completion": completion, "cached": prompt * 4 / 5,
                               "prefill": (Double(prompt) / 9_000 * 10).rounded() / 10, "generation": (Double(completion) / 41 * 10).rounded() / 10],
                    "reported": ["input": prompt / 5, "cacheRead": prompt * 4 / 5, "output": completion, "calls": requests],
                    "firstPrompt": harness.prompt, "largestPrompt": harness.context + 9_000 + place * 1_500,
                    "tools": ["calls": requests - 1, "errors": passed ? 0 : 1, "invalid": order % 9 == 0 ? harness.invalid / 2 : 0,
                              "editFailed": passed ? 0 : 1, "commandFailed": 2, "denied": 0],
                    "retries": 0, "compactions": 0, "turns": requests, "stop": timedOut ? "time" : "end_turn", "exit": timedOut ? -1 : 0,
                    "memory": ["modelPeak": 24 * gigabyte + place * 40_000_000, "harnessPeak": harness.id == "claude" ? 410_000_000 : 230_000_000,
                               "macPeak": 41 * gigabyte, "pressure": "normal", "swapGrowth": 0],
                    "thermal": "nominal", "contended": false,
                    "diff": ["files": passed ? 2 : 1, "added": 24 + place * 6, "removed": 7 + place],
                    "files": ["folder": "", "events": "", "errors": "", "verify": ""],
                    "steps": [["kind": "read", "text": "README.md", "result": "", "failed": false],
                              ["kind": "ran", "text": task.tests, "result": passed ? "exit 0" : "exit 1", "failed": !passed]],
                    "nonce": String(format: "%04x", order * 2_654_435 % 65_536),
                    "started": format.string(from: started.addingTimeInterval(Double(order) * 95)),
                ].merging(timedOut ? ["limit": "time"] : [:]) { $1 })
            }
        }
    }
    let identifier = format.string(from: started).prefix(19).replacingOccurrences(of: ":", with: "-") + "Z-demo"
    return [
        "schema": 2, "id": identifier, "state": "finished", "hot": false,
        "started": format.string(from: started), "finished": format.string(from: started.addingTimeInterval(Double(order) * 95 + 120)),
        "mac": ["chip": "Apple M5 Pro", "memoryGB": 64, "macOS": "27.2", "power": "ac", "lowPower": false],
        "setup": ["engine": "oMLX", "version": "0.8.6", "model": large, "window": 262_144, "sizeBytes": 23 * gigabyte, "unloadedOthers": true, "missing": [String]()],
        "suite": ["id": "work", "version": 2, "title": "Work", "tier": "standard", "preview": true, "tasks": tasks.map(\.id)],
        "settings": ["repeats": 3, "patience": 1.0, "order": "rotated", "maxTurns": 80, "keeping": "week"],
        "harnesses": harnesses.map { harness -> [String: Any] in
            ["id": harness.id, "name": harness.name, "version": harness.version, "args": ["<prompt>"],
             "coldStart": ["harness": harness.id, "seconds": harness.cold, "promptTokens": harness.prompt, "requests": 1,
                           "prefill": (Double(harness.prompt) / 9_000 * 10).rounded() / 10, "ok": true, "setup": false]]
        },
        "skipped": [[String: Any]](), "runs": runs,
    ].merging(provenance(tasks.map(\.id)).map { ["provenance": $0] } ?? [:]) { $1 }
}

/// Where the result's tasks came from, as the app records it for a run: the hashes of the Work suite and of each task
/// as the app ships them, so that the window marks the result Standard. The digest is the app's `BenchProvenance.digest`.
func provenance(_ ids: [String]) -> [String: Any]? {
    let suite = URL(fileURLWithPath: arguments[0]).appendingPathComponent("Contents/Resources/BenchmarkSuites/work")
    func hex(_ hasher: SHA256) -> String { hasher.finalize().map { String(format: "%02x", $0) }.joined() }
    func digest(_ folder: URL) -> String? {
        var files: [(path: String, url: URL)] = []
        for part in ["instruction.md", "task.json", "repo", "tests"] {
            let top = folder.appendingPathComponent(part)
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: top.path, isDirectory: &directory) else { continue }
            guard directory.boolValue else { files.append((part, top)); continue }
            guard let walker = FileManager.default.enumerator(atPath: top.path) else { return nil }
            while let relative = walker.nextObject() as? String {
                let name = (relative as NSString).lastPathComponent, type = walker.fileAttributes?[.type] as? FileAttributeType
                if name == ".DS_Store" || name == "__pycache__" || name.hasSuffix(".pyc") {
                    if type == .typeDirectory { walker.skipDescendants() }
                    continue
                }
                if type != .typeDirectory { files.append((part + "/" + relative, top.appendingPathComponent(relative))) }
            }
        }
        files.sort { Array($0.path.utf8).lexicographicallyPrecedes(Array($1.path.utf8)) }
        var hasher = SHA256()
        for file in files {
            let link = try? FileManager.default.destinationOfSymbolicLink(atPath: file.url.path)
            guard let content = link.map({ Data(("link:" + $0).utf8) }) ?? (try? Data(contentsOf: file.url)) else { return nil }
            hasher.update(data: Data(file.path.utf8) + [0] + Data(String(content.count).utf8) + [0])
            hasher.update(data: content)
        }
        return hex(hasher)
    }
    guard let listing = try? Data(contentsOf: suite.appendingPathComponent("suite.json")),
          let all = (try? JSONSerialization.jsonObject(with: listing) as? [String: Any])?["tasks"] as? [String] else { return nil }
    var hasher = SHA256(), hashes: [String: String] = [:]
    hasher.update(data: Data("suite.json".utf8) + [0] + Data(String(listing.count).utf8) + [0])
    hasher.update(data: listing)
    for id in all {
        guard let hash = digest(suite.appendingPathComponent(id)) else { return nil }
        hashes[id] = hash
        hasher.update(data: Data(id.utf8) + [0] + Data(hash.utf8) + [10])
    }
    let tasks = ids.compactMap { id -> [String: Any]? in
        guard let data = try? Data(contentsOf: suite.appendingPathComponent(id + "/task.json")),
              let task = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let hash = hashes[id] else { return nil }
        return ["id": id, "sha256": hash, "maxTurns": task["maxTurns"] as? Int ?? 150, "timeout": task["timeout"] as? Int ?? 1200]
    }
    guard tasks.count == ids.count else { return nil }
    return ["suite": hex(hasher), "tasks": tasks, "patience": 1.0, "turns": "proxy",
            "prompt": "{instruction}\n\nWork on your own until the task is done; there is no one to answer questions. When you are done, stop.\n\nRun {nonce}.",
            "nonce": "six hexadecimal digits, new for every run"]
}

// MARK: - In place of omlx-cli

/// What the window and the launcher script ask of omlx-cli. The demo's server is up already, so
/// `start` has nothing to do. A launch becomes the pretend chat.
@MainActor func standIn(_ arguments: [String]) -> Never {
    if arguments == ["start"] { exit(0) }
    if arguments == ["launch", "list"] {
        // As oMLX prints it: every integration it has, the desktop apps among them, and whether it finds each.
        print("Available integrations:")
        for (name, title, pretended) in Listed.harnesses {
            let found = Listed.real ? Listed.onPath(name) : pretended
            print("  " + name + String(repeating: " ", count: max(0, 12 - name.count)) + " \(title) (\(found ? "installed" : "not installed"))")
        }
        exit(0)
    }
    guard arguments.count >= 4, arguments[2] == "--model" else {
        fputs("usage: Demo launch <harness> --model <id> [-- <its own arguments>]\n", stderr)
        exit(2)
    }
    // oMLX starts nothing it does not find, and says how to install it.
    if let (name, title, pretended) = Listed.harnesses.first(where: { $0.0 == arguments[1] }), !(Listed.real ? Listed.onPath(name) : pretended) {
        print("\(title) is not installed.\nInstall: see oMLX's own hint")
        exit(1)
    }
    // SHELLSTAR_DEMO_CHAT names a program to run in the pretend chat's place, with the same arguments.
    // It puts anything at all into a chat's terminal, such as a measurement of the terminal itself.
    if let program = ProcessInfo.processInfo.environment["SHELLSTAR_DEMO_CHAT"], !program.isEmpty {
        var words: [UnsafeMutablePointer<CChar>?] = ([program] + arguments).map { strdup($0) }
        words.append(nil)
        execv(program, words)
        perror(program)
        exit(127)
    }
    PretendChat(tool: arguments[1], model: arguments[3], own: Array(arguments.dropFirst(4).drop { $0 == "--" })).run()
}

/// What the demo's oMLX lists: its name for each, what it calls it, and whether it is "installed".
/// In a type, because the stand-in runs from the top of this file, before a plain value down here is set.
///
/// With `SHELLSTAR_DEMO_REAL` set the list says what is really there: a harness is installed when the
/// `PATH` has a program of its name, which is how oMLX looks for one. The desktop apps are never
/// found that way. It goes with `SHELLSTAR_DEMO_CHAT` and Tests/harness.sh, which starts the real ones.
enum Listed {
    static let real = !(ProcessInfo.processInfo.environment["SHELLSTAR_DEMO_REAL"] ?? "").isEmpty
    static func onPath(_ name: String) -> Bool {
        guard !["claude_desktop", "codex_app", "dsh"].contains(name) else { return false }
        return (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").contains {
            FileManager.default.isExecutableFile(atPath: $0 + "/" + name)
        }
    }
    /// The pretend program of each harness: what it prints for its version, with % for the number,
    /// and what the pretend registry calls the newest.
    static let programs: [(name: String, title: String, package: String, version: String, newest: String, says: String)] = [
        ("claude", "Claude Code", "@anthropic-ai/claude-code", "2.1.332", "2.1.346", "% (Claude Code)"),
        ("codex", "Codex", "@openai/codex", "0.177.4", "0.177.4", "codex-cli %"),
        ("opencode", "OpenCode", "opencode-ai", "1.19.6", "1.19.6", "%"),
        ("hermes", "Hermes Agent", "", "1.0.3", "1.0.3", "Hermes Agent v% (2026.9.24)"),
        ("pi", "Pi", "@earendil-works/pi-coding-agent", "1.10.0", "1.10.0", "%"),
    ]
    static let harnesses = [
        ("claude", "Claude Code", true), ("claude_desktop", "Claude Desktop", true), ("codex", "Codex", true),
        ("codex_app", "Codex App", false), ("opencode", "OpenCode", true), ("openclaw", "OpenClaw", false),
        ("hermes", "Hermes Agent", true), ("pi", "Pi", true), ("vibe", "Mistral Vibe", false),
        ("copilot", "Copilot CLI", false), ("dsh", "DeepSeek Harness", false),
    ]
}

/// Columns a character takes in a terminal: two for East Asian wide characters and emoji, none for
/// marks and controls. Close enough for the chat's own text and for what is typed into it.
func columns(_ character: Character) -> Int {
    let scalars = character.unicodeScalars
    if scalars.contains(where: { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }) { return 2 }
    switch scalars.first!.value {
    case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
         0xFFE0...0xFFE6, 0x1F300...0x1FAFF, 0x20000...0x3FFFD: return 2
    case 0..<0x20, 0x7F..<0xA0: return 0
    default: return scalars.first!.properties.generalCategory == .nonspacingMark ? 0 : 1
    }
}
func columns(_ text: String) -> Int { text.reduce(0) { $0 + columns($1) } }

/// Text that stays on one row, with its colour and, for a hyperlink, its address.
struct Piece {
    var text: String
    /// The numbers of an SGR sequence: "1" is bold, "38;5;208" a colour of the 256, "38;2;255;90;0" one of 16 million.
    var style = ""
    var link = ""
    var shown: String {
        let styled = style.isEmpty ? text : "\u{1B}[\(style)m\(text)\u{1B}[0m"
        return link.isEmpty ? styled : "\u{1B}]8;;\(link)\u{1B}\\\(styled)\u{1B}]8;;\u{1B}\\"
    }
}
func words(_ text: String, _ style: String = "") -> [Piece] {
    text.split(separator: " ").map { Piece(text: String($0), style: style) }
}
/// Pieces that fill rows as wide as the window, or an empty row.
struct Paragraph {
    /// The first two columns of the first row: a mark, or the indent that the other rows get.
    var lead = "  "
    var pieces: [Piece] = []
    func rows(_ width: Int) -> [String] {
        guard !pieces.isEmpty else { return [""] }
        var rows = [lead], used = 2
        for piece in pieces {
            let wide = columns(piece.text)
            if used > 2 && used + 1 + wide > width { rows.append("  "); used = 2 }
            if used > 2 { rows[rows.count - 1] += " "; used += 1 }
            rows[rows.count - 1] += piece.shown
            used += wide
        }
        return rows
    }
}

/// The pipe that signals arrive on. Its writing end is all that a signal handler can reach.
enum Wake {
    nonisolated(unsafe) static var reading: Int32 = -1
    nonisolated(unsafe) static var writing: Int32 = -1
}

/// A chat that looks and behaves like one in a terminal coding tool, without a model behind it.
///
/// Like such a tool it stays on the terminal's main screen, so what was said scrolls into the
/// terminal's history. Below that it keeps a few rows that it draws again after every change: the
/// words of the answer so far, the box with what was typed, and a line of state.
///
/// It reads keys in raw mode, the kitty keyboard protocol and bracketed paste included, sets the
/// window title, writes hyperlinks, rings the bell and posts a notification when an answer is
/// complete, and puts the terminal back as it found it. `/exit`, `/fail`, `/hang` and `/long` are
/// there to try how the window takes each ending.
///
/// Where the demo names a folder for it (`SHELLSTAR_DEMO_RECORDS`), it also keeps the two records the window
/// reads about a running chat, laid out as Claude Code lays them out: the list of running sessions and
/// the transcript, with the model, the effort and the tokens of each reply. `/model` and `/effort`
/// change what the next reply says. Without that folder nothing is written anywhere.
@MainActor final class PretendChat {
    let tool, folder: String
    var model: String
    let own: [String]
    /// The project folder as the system calls it, the session's name, and where its records go.
    let path: String
    let session = UUID().uuidString.lowercased()
    /// Whether it stands in for Claude Code, which alone keeps these records and reports what it is doing.
    var claude: Bool { tool == "claude" }
    var records: URL? {
        claude ? ProcessInfo.processInfo.environment["SHELLSTAR_DEMO_RECORDS"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } : nil
    }
    var effort = "high"
    var transcript: [Paragraph] = []
    /// The paragraphs of the answer still to come, and how many pieces of the first are out.
    var answer: [Paragraph] = [], told = 0
    /// Seconds between two words, and when the next one is due.
    let pace = 0.02
    var due = 0.0
    var typed: [Character] = [], caret = 0
    var topic = "", note = ""
    /// In a tidy chat, the first message in full: the record keeps it, as Claude Code's does, and the title has a summary.
    var asked = ""
    var messages = 0
    var width = 80, height = 24
    /// What the next write sends to the terminal.
    var out = ""
    /// The rows of the live part above the row with the cursor.
    var above = 0
    /// Bytes from the keyboard that are not yet a whole key, and whether they are part of a paste.
    var pending: [UInt8] = [], pasting = false
    /// Whether the terminal said that it reports keys the kitty way.
    var kitty = false
    /// A pretend question or permission that is on its way: when it is due, and what it asks.
    var asking: (due: Double, kind: String, message: String, shown: String)?
    /// Whether the chat waits for an answer to one. Return gives it.
    var blocked = false
    /// When a turn that the model's server refuses ends, after a moment of pretend work.
    var failing: Double?
    /// The pretend agent's steps in the chat's browser, while they run.
    var browsing: Process?
    /// Whether the turn of /stuck goes on, until Esc stops it.
    var circling = false
    /// In a tidy chat, the command that the answer asks to run once its first part is out, and the part
    /// that follows once it may.
    var command = "", after: [Paragraph] = []
    var saved = termios()

    init(tool: String, model: String, own: [String]) {
        (self.tool, self.model, self.own) = (tool, model, own)
        // The folder as the launcher named it, which for a folder in /var is not what the system calls it.
        let environment = ProcessInfo.processInfo.environment
        let path = environment["PWD"] ?? FileManager.default.currentDirectoryPath, home = environment["HOME"] ?? NSHomeDirectory()
        folder = path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        self.path = path
    }

    // MARK: The records Claude Code would keep

    var listing: URL? { records?.appendingPathComponent("sessions/\(getpid()).json") }
    /// Says that this process runs a session, as Claude Code does when it starts.
    func enlist() {
        guard let listing else { return }
        try? FileManager.default.createDirectory(at: listing.deletingLastPathComponent(), withIntermediateDirectories: true)
        let record: [String: Any] = ["pid": Int(getpid()), "sessionId": session, "cwd": path, "kind": "interactive", "entrypoint": "cli",
                                     "startedAt": Int(Date().timeIntervalSince1970 * 1000)]
        try? JSONSerialization.data(withJSONObject: record).write(to: listing)
    }
    /// Adds the newest reply to the transcript: who answered, with what effort, and how full the context is.
    /// With `error`, the record Claude Code writes in place of a reply that the model's server refused.
    func record(error: String? = nil) {
        guard let records else { return }
        let name = String(path.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "-" })
        let file = records.appendingPathComponent("projects/\(name)/\(session).jsonl")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var lines: [[String: Any]] = []
        if !FileManager.default.fileExists(atPath: file.path) {
            lines.append(["type": "user", "entrypoint": "cli", "promptSource": "typed", "isSidechain": false,
                          "message": ["role": "user", "content": !asked.isEmpty ? asked : topic.isEmpty ? "A pretend chat" : topic]])
        }
        if let error {
            lines.append(["type": "user", "isSidechain": false, "message": ["role": "user", "content": "Summarise every log in the project"]])
            lines.append(["type": "assistant", "isSidechain": false, "isApiErrorMessage": true, "apiErrorStatus": 507,
                          "message": ["model": "<synthetic>", "role": "assistant", "content": [["type": "text", "text": error]]]])
        } else {
            lines.append(["type": "assistant", "isSidechain": false, "effort": effort,
                          "message": ["model": model, "usage": ["input_tokens": 420, "cache_read_input_tokens": 12_000 + messages * 6_400,
                                                                 "output_tokens": 380]]])
        }
        guard let handle = FileHandle(forWritingAtPath: file.path) ?? {
            FileManager.default.createFile(atPath: file.path, contents: nil)
            return FileHandle(forWritingAtPath: file.path)
        }() else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        for line in lines { try? handle.write(contentsOf: (try! JSONSerialization.data(withJSONObject: line)) + Data("\n".utf8)) }
    }

    // MARK: The terminal

    func run() -> Never {
        guard tcgetattr(0, &saved) == 0, isatty(1) == 1 else {
            fputs("The pretend chat needs a terminal.\n", stderr)
            exit(2)
        }
        enlist()
        var ends: [Int32] = [0, 0]
        pipe(&ends)
        (Wake.reading, Wake.writing) = (ends[0], ends[1])
        _ = fcntl(Wake.writing, F_SETFL, O_NONBLOCK)
        for number in [SIGWINCH, SIGHUP, SIGTERM, SIGINT] {
            signal(number) { number in
                var byte = UInt8(truncatingIfNeeded: number)
                _ = write(Wake.writing, &byte, 1)
            }
        }
        // Keys arrive as they are pressed and unechoed, Ctrl+C is a key like any other, and what is
        // written reaches the terminal unchanged.
        var raw = saved
        raw.c_iflag &= ~tcflag_t(BRKINT | ICRNL | INPCK | ISTRIP | IXON)
        raw.c_oflag &= ~tcflag_t(OPOST)
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | IEXTEN | ISIG)
        withUnsafeMutableBytes(of: &raw.c_cc) { $0[Int(VMIN)] = 1; $0[Int(VTIME)] = 0 }
        tcsetattr(0, TCSANOW, &raw)
        _ = measure()
        // Tell keys apart the kitty way (Shift+Return from Return), ask whether that took, and have
        // pasted text marked as such.
        out += "\u{1B}[>1u\u{1B}[?u\u{1B}[?2004h"
        title()
        report("idle")
        say(opening())
        while true {
            refresh()
            var wait = answer.isEmpty ? -1 : max(Int32((due - uptime()) * 1000), 0)
            if let asking { wait = max(Int32((asking.due - uptime()) * 1000), 0) }
            if let failing { wait = max(Int32((failing - uptime()) * 1000), 0) }
            // An Esc byte alone is the Esc key once nothing follows it. Otherwise it begins a longer key.
            if pending == [0x1B] { wait = wait < 0 ? 30 : min(wait, 30) }
            var sources = [pollfd(fd: 0, events: Int16(POLLIN), revents: 0), pollfd(fd: Wake.reading, events: Int16(POLLIN), revents: 0)]
            guard poll(&sources, 2, wait) >= 0 else { continue }
            if sources[1].revents != 0 { signals() }
            if sources[0].revents != 0 {
                var bytes = [UInt8](repeating: 0, count: 4096)
                let count = read(0, &bytes, bytes.count)
                guard count > 0 else { quit(1) }   // the terminal is gone
                pending += bytes[..<count]
                keys(alone: false)
            } else if pending == [0x1B] {
                keys(alone: true)
            }
            if !answer.isEmpty && uptime() >= due { word() }
            if let asking, uptime() >= asking.due { ask(asking.kind, asking.message, asking.shown) }
            if let failing, uptime() >= failing { refused() }
        }
    }
    /// Tells the terminal what the chat is doing, the way Claude Code does (OSC 7501, the program
    /// status protocol): idle, working, done, or blocked on a permission or a question.
    func report(_ state: String, kind: String? = nil, message: String? = nil) {
        // Only Claude Code speaks this protocol. Another harness rings the bell when it is blocked.
        guard claude else {
            if state == "blocked" { out += "\u{07}" }
            return
        }
        out += "\u{1B}]7501;state=\(state)" + (state == "clear" ? "" : ":app=claude-code") + (kind.map { ":kind=" + $0 } ?? "")
            + (message.map { ":msg=" + Data($0.utf8).base64EncodedString() } ?? "") + "\u{07}"
    }
    /// The question is on the screen, and the chat waits for Return.
    func ask(_ kind: String, _ message: String, _ shown: String) {
        asking = nil
        blocked = true
        note = "Return answers"
        // In a tidy chat what the command printed follows the question at once.
        let tidy = PretendChat.tidy && kind == "permission"
        say([Paragraph(lead: "\u{1B}[38;5;208m?\u{1B}[0m ", pieces: [Piece(text: shown, style: "1")]
            + words(tidy ? "Return allows it." : "Press Return to answer.", "2"))] + (tidy ? [] : [Paragraph()]))
        report("blocked", kind: kind, message: message)
    }
    func uptime() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
    /// Reads the window's size, and says whether it changed.
    func measure() -> Bool {
        var size = winsize()
        guard ioctl(1, TIOCGWINSZ, &size) == 0, size.ws_col > 0, size.ws_row > 0,
              (Int(size.ws_col), Int(size.ws_row)) != (width, height) else { return false }
        (width, height) = (Int(size.ws_col), Int(size.ws_row))
        return true
    }
    func signals() {
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = read(Wake.reading, &bytes, bytes.count)
        for number in bytes.prefix(max(count, 0)).map(Int32.init) {
            guard number == SIGWINCH else {
                // Ended by the signal, as the one who sent it expects to find it.
                leave()
                signal(number, SIG_DFL)
                kill(getpid(), number)
                exit(128 + number)
            }
            guard measure() else { continue }
            // The terminal has wrapped its rows anew, each terminal in its own way, so where the live
            // part begins can no longer be counted. Everything is written again, history included.
            out += "\u{1B}[H\u{1B}[2J\u{1B}[3J"
            above = 0
            for paragraph in transcript { out += paragraph.rows(width).joined(separator: "\r\n") + "\r\n" }
        }
    }
    func title() {
        let name = PretendChat.tidy ? (topic.isEmpty ? self.name : topic) : topic.isEmpty ? "Pretend chat" : "Pretend: " + topic
        out += "\u{1B}]0;\(answer.isEmpty ? "✳" : "⠂") \(name)\u{07}"
    }
    func flush() {
        // One synchronized update, so that the terminal never shows the live part half drawn.
        var bytes = Array(("\u{1B}[?2026h" + out + "\u{1B}[?2026l").utf8)
        out = ""
        while !bytes.isEmpty {
            let count = write(1, bytes, bytes.count)
            if count > 0 { bytes.removeFirst(count) } else if errno == EAGAIN { usleep(2000) } else if errno != EINTR { return }
        }
    }
    /// Puts the terminal back as it was found. What was said stays on it, the live part goes.
    func leave() {
        if let listing { try? FileManager.default.removeItem(at: listing) }
        erase()
        report("clear")
        out += "\u{1B}[<u\u{1B}[?2004l\u{1B}[0m"
        flush()
        tcsetattr(0, TCSANOW, &saved)
    }
    func quit(_ status: Int32) -> Never {
        leave()
        exit(status)
    }

    // MARK: Drawing

    func erase() {
        out += "\r" + (above > 0 ? "\u{1B}[\(above)A" : "") + "\u{1B}[J"
        above = 0
    }
    func refresh() {
        erase()
        let (rows, row, column) = live()
        // Without wrapping, a row too wide for the window is cut: the rows drawn are the rows counted.
        out += "\u{1B}[?7l" + rows.joined(separator: "\r\n") + "\u{1B}[?7h\r"
        if rows.count - 1 > row { out += "\u{1B}[\(rows.count - 1 - row)A" }
        if column > 0 { out += "\u{1B}[\(column)C" }
        above = row
        flush()
    }
    /// Adds finished paragraphs to what was said, above the live part.
    func say(_ paragraphs: [Paragraph]) {
        erase()
        for paragraph in paragraphs { out += paragraph.rows(width).joined(separator: "\r\n") + "\r\n" }
        transcript = (transcript + paragraphs).suffix(2000)
    }
    /// The rows of the live part, and where in them the cursor belongs.
    func live() -> (rows: [String], row: Int, column: Int) {
        var rows = told > 0 ? Paragraph(lead: answer[0].lead, pieces: Array(answer[0].pieces.prefix(told))).rows(width) : []
        let boxed = width >= 20 && height >= 6
        let room = boxed ? width - 6 : max(width - 3, 1)
        // The typed text, broken where a row is full and where it has a new line.
        var text = [""], used = [0], at = (row: 0, column: 0)
        for index in 0...typed.count {
            let character = index < typed.count ? typed[index] : " "   // the cursor can stand after the last one
            let wide = columns(character)
            if character != "\n" && used[used.count - 1] + wide > room { text.append(""); used.append(0) }
            if index == caret { at = (text.count - 1, used[used.count - 1]) }
            if character == "\n" { text.append(""); used.append(0); continue }
            text[text.count - 1].append(character)
            used[used.count - 1] += wide
        }
        // In a low window only the rows around the cursor fit.
        let most = max(height - (boxed ? 4 : 1), 1), first = max(min(at.row, text.count - most), 0)
        let edge = "\u{1B}[38;5;244m", plain = "\u{1B}[0m", rule = String(repeating: "─", count: max(width - 2, 0))
        if boxed { rows.append("\(edge)╭\(rule)╮\(plain)") }
        let caretRow = rows.count + at.row - first
        for index in first..<min(first + most, text.count) {
            let line = (index == 0 ? "> " : "  ") + text[index]
            rows.append(boxed ? "\(edge)│\(plain) \(line)\(String(repeating: " ", count: room - used[index])) \(edge)│\(plain)" : line)
        }
        if boxed {
            let state = PretendChat.tidy ? [note, "\(model) · \(effort) effort"]
                : [note, "\(width)×\(height)", kitty ? "kitty keyboard" : "plain keyboard", "/exit /fail /hang /long /ask /permit"]
            rows.append("\(edge)╰\(rule)╯\(plain)")
            rows.append("\u{1B}[2m  " + state.filter { !$0.isEmpty }.joined(separator: " · ").prefix(width - 3) + plain)
        }
        let cut = max(rows.count - height, 0)
        return (Array(rows.dropFirst(cut)), max(caretRow - cut, 0), (boxed ? 4 : 2) + at.column)
    }

    // MARK: Keys

    /// Takes whole keys off the front of `pending`. `alone` says that nothing followed a single Esc byte.
    func keys(alone: Bool) {
        while let byte = pending.first {
            if pasting {
                // Text between the paste marks goes in as it is: a Return in it sends nothing.
                let end = Array("\u{1B}[201~".utf8)
                guard let stop = pending.indices.first(where: { pending[$0...].starts(with: end) }) else { return }
                let pasted = String(decoding: pending[..<stop], as: UTF8.self)
                pending.removeFirst(stop + end.count)
                pasting = false
                insert(pasted)
                note = "pasted \(pasted.count) characters as one piece"
            } else if byte == 0x1B {
                guard pending.count > 1 else {
                    if alone { pending = []; key(27, 0) }
                    return
                }
                if pending[1] == UInt8(ascii: "[") {
                    guard let last = pending.indices.dropFirst(2).first(where: { (0x40...0x7E).contains(pending[$0]) }) else { return }
                    let numbers = String(decoding: pending[2..<last], as: UTF8.self), final = Character(UnicodeScalar(pending[last]))
                    pending.removeFirst(last + 1)
                    sequence(numbers, final)
                } else {
                    // Option+Return is Esc and Return. Other keys with Option are not used here.
                    if pending[1] == 0x0D { insert("\n") }
                    pending.removeFirst(2)
                }
            } else if byte < 0x20 || byte == 0x7F {
                pending.removeFirst()
                // Without the kitty protocol Ctrl with a letter is the letter's place in the alphabet.
                switch byte {
                case 0x0D: key(13, 0)
                case 0x7F, 0x08: key(127, 0)
                default: key(Int(byte) + 96, 4)
                }
            } else {
                // Text, up to the next control byte. The bytes of a character may arrive in two reads.
                let end = pending.firstIndex { $0 < 0x20 || $0 == 0x7F } ?? pending.count
                var whole = end
                while whole > 0 && pending[whole - 1] & 0xC0 == 0x80 { whole -= 1 }
                if whole > 0 && pending[whole - 1] >= 0xC0 { whole -= 1 }
                if whole < end, String(validating: pending[whole..<end], as: UTF8.self) != nil { whole = end }
                guard whole > 0 || end < pending.count else { return }
                insert(String(decoding: pending[..<max(whole, 1)], as: UTF8.self))
                pending.removeFirst(max(whole, 1))
            }
        }
    }
    /// A control sequence: `ESC [`, numbers, and a final character that says what it is.
    func sequence(_ numbers: String, _ final: Character) {
        let fields = numbers.split(separator: ";", omittingEmptySubsequences: false).map { Int($0.prefix { $0 != ":" }) ?? 1 }
        let modifiers = (fields.count > 1 ? fields[1] : 1) - 1
        switch final {
        case "u" where numbers.hasPrefix("?"): kitty = numbers != "?0"   // the answer to the question at the start
        case "u": key(fields[0], modifiers)                              // a key, the kitty way
        case "~" where fields[0] == 27 && fields.count > 2: key(fields[2], modifiers)   // a key, the xterm way
        case "~" where fields[0] == 200: pasting = true
        case "~" where fields[0] == 3: if caret < typed.count { typed.remove(at: caret) }
        case "D": caret = max(caret - 1, 0)
        case "C": caret = min(caret + 1, typed.count)
        case "H": caret = 0
        case "F": caret = typed.count
        default: break   // Up and Down, and what the terminal says about itself
        }
    }
    /// A key by its Unicode number, with the kitty protocol's modifiers: 1 is Shift, 2 Option, 4 Control.
    func key(_ code: Int, _ modifiers: Int) {
        let control = modifiers & 4 != 0
        switch (code, control) {
        case (13, _): if modifiers == 0 { send() } else { insert("\n") }
        case (106, true): insert("\n")   // Ctrl+J
        case (127, _): if caret > 0 { caret -= 1; typed.remove(at: caret) }
        case (27, _), (99, true):
            // Esc and Ctrl+C stop the answer. Ctrl+C also empties the box, and quits when it is empty.
            if !answer.isEmpty {
                say([Paragraph(lead: answer[0].lead, pieces: Array(answer[0].pieces.prefix(told))), remark("Interrupted.")])
                (answer, told, command, after) = ([], 0, "", [])
                title()
                report("idle")
            } else if circling {
                // The turn of /stuck has no answer to cut: it stops, as Claude Code's does.
                (circling, note) = (false, "")
                say([remark("Interrupted."), Paragraph()])
                title()
                report("idle")
            } else if code == 99 {
                if typed.isEmpty { quit(0) }
                (typed, caret) = ([], 0)
            }
        case (100, true): quit(0)
        case (97, true): caret = 0
        case (101, true): caret = typed.count
        case (117, true): (typed, caret) = ([], 0)
        default: break
        }
    }
    /// Typed or pasted text goes in where the cursor is.
    func insert(_ text: String) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let characters = lines.replacingOccurrences(of: "\t", with: "    ").filter { $0 == "\n" || columns($0) > 0 }
        typed.insert(contentsOf: characters, at: caret)
        caret += characters.count
        note = ""
    }

    // MARK: The conversation

    func remark(_ text: String) -> Paragraph { Paragraph(pieces: words(text, "2")) }
    func opening() -> [Paragraph] {
        // Each harness has its own words for going on: "--continue", or Codex's "resume --last".
        let last = own.contains("--continue") || own.contains("--last")
        if PretendChat.tidy {
            // A short header, and for a chat that goes on, the end of what was said before.
            let version = Listed.programs.first { $0.name == tool }?.version
            var paragraphs = [
                Paragraph(),
                Paragraph(lead: "\u{1B}[38;5;208m✳\u{1B}[0m ", pieces: [Piece(text: name, style: "1")] + words(version ?? "", "2")),
                Paragraph(pieces: [Piece(text: model, style: "38;5;208")] + words("· " + folder, "2")),
                Paragraph(),
            ]
            if last || ["--resume", "resume"].contains(own.first ?? "") {
                let script = PretendChat.script(path)
                topic = script.title
                paragraphs += [Paragraph(lead: "\u{1B}[2m>\u{1B}[0m ", pieces: words(script.prompt, "2")),
                               Paragraph(lead: "\u{1B}[2m●\u{1B}[0m ", pieces: words(script.summary, "2")), Paragraph()]
            }
            return paragraphs
        }
        var paragraphs = [
            Paragraph(),
            Paragraph(lead: "\u{1B}[38;5;208m✳\u{1B}[0m ", pieces: [Piece(text: "Pretend chat", style: "1")]
                + words("in place of \(Listed.harnesses.first { $0.0 == tool }?.1 ?? tool) for the demo. Nothing here reaches a model.", "2")),
            Paragraph(pieces: words("model", "2") + [Piece(text: model, style: "38;5;208")] + words("in", "2") + [Piece(text: folder)]),
            remark("Every answer is the same canned text. /exit or Ctrl+D quits, /fail quits with status 3, "
                + "/hang stops answering for good, /long prints 300 lines. /ask and /permit wait three "
                + "seconds and then ask for an answer. /model and /effort with a name change what the "
                + "next answer is recorded with. /oom ends a turn as oMLX's memory guard does, /stuck "
                + "runs one failing command five times, and /browse uses the browser beside the chat."),
            Paragraph(),
        ]
        if last || ["--resume", "resume"].contains(own.first ?? "") {
            // Without a session the real tool lists its chats to choose from. Here one is as good as another.
            let which = last ? "Continuing the last pretend chat."
                : own.count > 1 ? "Resuming pretend chat \(own[1])." : "Resuming a pretend chat."
            paragraphs += [
                remark(which),
                Paragraph(lead: "\u{1B}[2m>\u{1B}[0m ", pieces: words("What did we talk about before?", "2")),
                Paragraph(lead: "\u{1B}[2m●\u{1B}[0m ", pieces: words("Nothing. This earlier conversation is made up as well.", "2")),
                Paragraph(),
            ]
        }
        return paragraphs
    }
    func send() {
        let message = String(typed).trimmingCharacters(in: .whitespacesAndNewlines)
        if blocked {
            // Any Return answers a pretend question, and the pretend work goes on to its canned answer.
            (blocked, typed, caret, note) = (false, [], 0, "")
            messages += 1
            answer = after.isEmpty ? [Paragraph()] + canned(message.count, 1) : after
            after = []
            (told, due) = (0, uptime() + pace)
            report("working")
            title()
            return
        }
        guard !message.isEmpty else { return }
        guard answer.isEmpty, asking == nil else { note = "Esc stops the answer"; return }
        (typed, caret, note, circling) = ([], 0, "", false)
        // /oom stands for a prompt too long for the Mac's memory, and shows one; in a tidy chat /stuck shows the prompt
        // that sent the model in circles.
        let shown = message == "/oom" ? PretendChat.longPrompt : message == "/stuck" && PretendChat.tidy ? PretendChat.stuckPrompt : message
        let lines = shown.split(separator: "\n", omittingEmptySubsequences: false)
        // A tidy chat wraps a long prompt between words, as a real one does.
        say(lines.enumerated().map {
            Paragraph(lead: $0.offset == 0 ? "\u{1B}[1m>\u{1B}[0m " : "  ",
                      pieces: PretendChat.tidy ? words(String($0.element), "1") : [Piece(text: String($0.element), style: "1")])
        })
        switch message {
        case "/exit": quit(0)
        case "/fail":
            say([remark("A pretend failure: quitting with status 3.")])
            quit(3)
        case "/hang":
            // What a tool that has stopped responding looks like from outside: only SIGKILL ends it.
            // It lasts as long as the program that started it, so that none is left behind for good.
            // It says so once it is true: whoever reads it may send a signal at once.
            signal(SIGHUP, SIG_IGN)
            signal(SIGTERM, SIG_IGN)
            say([remark("A pretend hang: no key is read from here on, and SIGHUP and SIGTERM are ignored.")])
            refresh()
            while getppid() != 1 { sleep(1) }
            exit(1)
        case "/ask", "/permit":
            // Three seconds of pretend work, so that there is time to look at something else first.
            if topic.isEmpty { topic = String(message.dropFirst()) }
            note = "working for three seconds"
            asking = message == "/ask"
                ? (uptime() + 3, "question", "answer: Which colour should the note use? (Red · Blue)", "Which colour should the note use?")
                : (uptime() + 3, "permission", "approve Bash: echo pretend > note.txt", "Run echo pretend > note.txt?")
            report("working")
        case _ where message.hasPrefix("/model ") || message.hasPrefix("/effort "):
            let name = String(message.drop { $0 != " " }.dropFirst()).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }) else {
                say([remark("A name of letters, digits, hyphens and dots, please.")])
                break
            }
            if message.hasPrefix("/model ") { model = name } else { effort = name }
            say([remark("The next answer is recorded with model \(model) and effort \(effort).")])
        case "/oom":
            // A turn that oMLX's memory guard refuses: Claude Code writes the error in place of a reply, and says the
            // turn is done. The window reads that record and marks the chat as stopped.
            guard records != nil else {
                say([remark("Only the pretend Claude Code keeps the records that tell a refused turn.")])
                break
            }
            note = "reading the prompt"
            failing = uptime() + 2
            report("working")
        case _ where message == "/browse" || message.hasPrefix("/browse "):
            browse(message == "/browse" ? "http://127.0.0.1:5173" : String(message.dropFirst("/browse ".count)).trimmingCharacters(in: .whitespaces))
        case "/stuck":
            // A turn that goes in circles: the same failing command, five times, told to the app's hook helper as
            // Claude Code's hooks tell it, so the window says the chat may be stuck. The turn goes on until the
            // person interrupts it or sends another message.
            if topic.isEmpty { (topic, asked) = ("Make the contrast test pass", PretendChat.stuckPrompt) }
            let test = "npm run test:contrast", error = "SyntaxError: tokens/color.json: Unexpected token } in JSON at position 1841"
            var work = [Paragraph()] + PretendChat.said("I'll run the contrast test after the change to the tokens.")
            for _ in 1...5 {
                work += PretendChat.step("Bash(\(test))", "Error: " + error)
                    + PretendChat.said("The test can't read the tokens. I'll run it again to see whether it passes now.")
            }
            say(work)
            (note, circling) = ("running the contrast test", true)
            report("working")
            title()
            PretendChat.fail(ToolUse(tool: "Bash", input: test), error: error, times: 5, session: session)
        case "/long":
            say((1...300).map { Paragraph(pieces: [Piece(text: String($0), style: "38;5;\(16 + $0 % 216)")] + words("of 300 pretend lines", "2")) })
        case _ where PretendChat.tidy && path.hasSuffix("/coffee-store"):
            // The coffee shop's chat sends the pretend agent to the shop in the browser, whatever it is asked.
            if topic.isEmpty { (topic, asked) = ("Check the cart in the browser", lines.joined(separator: " ")) }
            title()
            browse("http://127.0.0.1:5173")
        default:
            messages += 1
            if PretendChat.tidy {
                let script = PretendChat.script(path, turn: messages)
                if topic.isEmpty { (topic, asked) = (script.title, lines.joined(separator: " ")) }
                (answer, command, after) = ([Paragraph()] + script.work, script.command, script.rest)
                if !script.calls.isEmpty { PretendChat.use(script.calls, after: 1, session: session) }
            } else {
                if topic.isEmpty { topic = String(lines[0].prefix(40)) }
                answer = [Paragraph()] + canned(message.count, lines.count)
            }
            (told, due) = (0, uptime() + pace)
            report("working")
            title()
        }
    }
    static let longPrompt = "Summarise every log in the project"
    static let stuckPrompt = "The contrast test fails since my last change to the tokens. Make it pass."
    /// The end of a turn that oMLX refused for want of memory, as Claude Code shows and records it.
    func refused() {
        failing = nil
        note = ""
        let error = #"API Error: 507 {"error":{"message":"Prompt needs more memory than the prefill memory guard allows","type":"insufficient_memory","omlx_code":"prefill_memory_exceeded"}}"#
        record(error: error)
        say([Paragraph(lead: "  ", pieces: [Piece(text: "⎿", style: "2")] + words(error, "38;5;160")), Paragraph()])
        title()
        report("done")
    }
    /// The pretend agent's turn in the chat's browser, through `shellstar-browser` as a harness's tools go: it opens the
    /// address, goes to the products and puts two in the cart. The steps suit the shop of Tests/BrowserBench
    /// (`node Tests/BrowserBench/serve.js 5173`); on another site the ones it does not find are passed over.
    func browse(_ address: String) {
        guard let helper = ProcessInfo.processInfo.environment["SHELLSTAR_BROWSER_HELPER"], FileManager.default.isExecutableFile(atPath: helper),
              browsing?.isRunning != true else {
            say([remark(browsing?.isRunning == true ? "The pretend agent is still at work in the browser."
                        : "This chat has no browser: turn on Let Agents Use a Browser and start a new chat."), Paragraph()])
            return
        }
        let steps = """
            h="$SHELLSTAR_BROWSER_HELPER" site="${1%/}"
            ref() { "$h" find "$1" "$2" 2>/dev/null | sed -n 's/.*\\[\\(e[0-9][0-9]*\\)\\].*/\\1/p' | head -n 1; }
            click() { r=$(ref "$1" "$2"); [ -n "$r" ] && "$h" click "$r"; sleep 1.6; }
            "$h" show; "$h" open "$site/reset"; sleep 1.6
            click link Products
            "$h" wait "Notebook" --timeout 10
            click button "Add Mug to Cart"
            click button "Add Notebook to Cart"
            "$h" console
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", steps, "sh", address]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            say([remark("The pretend agent could not start: \(error.localizedDescription)"), Paragraph()])
            return
        }
        browsing = process
        let tool = "\u{1B}[38;5;208m●\u{1B}[0m "
        say([Paragraph(lead: tool, pieces: words("I'll check the cart in the browser beside this chat.")), Paragraph()]
            + ["browser_open(\"\(address)/reset\")", "browser_click(link \"Products\")", "browser_wait(\"Notebook\")",
               "browser_click(button \"Add Mug to Cart\")", "browser_click(button \"Add Notebook to Cart\")", "browser_console()"]
                .map { Paragraph(lead: tool, pieces: [Piece(text: "shellstar-browser", style: "1")] + words("· " + $0, "2")) }
            + [Paragraph()])
    }
    /// Brings out the next word of the answer. A paragraph that is complete joins what was said.
    func word() {
        told += 1
        due = uptime() + pace
        guard told >= answer[0].pieces.count else { return }
        say([answer.removeFirst()])
        told = 0
        guard answer.isEmpty else { return }
        if !command.isEmpty {
            // A tidy chat asks before it runs its command, and goes on once it may.
            asking = (uptime() + 0.6, "permission", "approve Bash: \(command)", "Run \(command)?")
            command = ""
            record()
            return
        }
        // Complete: the title says so, the bell rings, and the terminal is asked to post a notification.
        title()
        record()
        report("done")
        out += "\u{07}\u{1B}]9;" + (PretendChat.tidy ? "\(name): \(topic)" : "Pretend chat: answer \(messages) is complete") + "\u{07}"
    }

    // MARK: A tidy chat

    /// For the README's pictures (`SHELLSTAR_DEMO_TIDY`): the chat reads like a real one, with a short header, an
    /// answer that fits the project, and a command that it asks to run before it goes on.
    static let tidy = !(ProcessInfo.processInfo.environment["SHELLSTAR_DEMO_TIDY"] ?? "").isEmpty
    /// The harness's name, as oMLX lists it.
    var name: String { Listed.harnesses.first { $0.0 == tool }?.1 ?? tool }
    /// What a tidy chat says in a project: the prompt it fits, its work up to the command it asks to run,
    /// and the rest, which ends with what it did.
    struct Script {
        /// The first message, and the summary of it that the chat's title shows.
        let prompt: String, title: String
        let work: [Paragraph]
        let command: String
        let rest: [Paragraph]
        /// The tool calls of the work that reach the network, which are made for real.
        var calls: [ToolUse] = []
        var summary: String { rest.last { !$0.pieces.isEmpty }.map { $0.pieces.map(\.text).joined(separator: " ") } ?? "" }
    }
    static func said(_ text: String) -> [Paragraph] { [Paragraph(lead: "● ", pieces: words(text)), Paragraph()] }
    /// A tool the agent used, and what came of it.
    static func step(_ call: String, _ result: String? = nil) -> [Paragraph] {
        [Paragraph(lead: "\u{1B}[32m●\u{1B}[0m ", pieces: [Piece(text: call, style: "1")])]
            + (result.map { [Paragraph(pieces: [Piece(text: "⎿", style: "2")] + words($0, "2")), Paragraph()] } ?? [])
    }
    /// The lines of a change by their numbers: "-" marks one taken out, "+" one put in.
    static func change(_ lines: [(Int, String, String)]) -> [Paragraph] {
        lines.map { number, mark, text in
            let line = String(repeating: " ", count: 6 - String(number).count) + "\(number) \(mark.isEmpty ? " " : mark)  \(text)"
            return Paragraph(pieces: [Piece(text: line, style: mark == "-" ? "31" : mark == "+" ? "32" : "2")])
        } + [Paragraph()]
    }
    /// What the chat in a folder does for its first message, and for the next ones.
    static func script(_ path: String, turn: Int = 1) -> Script {
        if path.hasSuffix("/design-system") && turn > 1 {
            let page = "https://www.w3.org/TR/WCAG22/", tags = "git ls-remote --tags https://github.com/tmcw/wcag-contrast"
            return Script(
                prompt: "Does the contrast test still follow WCAG 2.2, and is there a newer wcag-contrast?",
                title: "Fix button contrast in dark mode",
                work: said("I'll read what WCAG 2.2 asks for, then look for a newer release of the package.")
                    + step("Fetch(\(page))", "Received the page (200 OK)")
                    + said("WCAG 2.2 still asks for 4.5:1 for text (1.4.3), and 3:1 for large text and for the edges of controls (1.4.11).")
                    + step("Bash(npm view wcag-contrast version)", "3.0.0")
                    + step("Bash(\(tags))", "v3.0.0 is the newest tag")
                    + said("The test checks 4.5:1 and 3:1 already, and wcag-contrast 3.0.0 is still the newest release. Nothing needs to change."),
                command: "", rest: [],
                calls: [ToolUse(tool: "WebFetch", input: page), ToolUse(tool: "Bash", input: "npm view wcag-contrast version"),
                        ToolUse(tool: "Bash", input: tags)])
        }
        if path.hasSuffix("/design-system") {
            return Script(
                prompt: "The primary button is hard to read in dark mode. Fix the colour tokens and check the other buttons.",
                title: "Fix button contrast in dark mode",
                work: said("I'll check the colour tokens of the buttons.")
                    + step("Read(tokens/color.json)", "Read 112 lines")
                    + said("The dark primary button puts #D0D7F7 text on #4263EB: a contrast of 3.5:1, under the 4.5:1 that WCAG AA asks for.")
                    + step("Update(tokens/color.json)", "Updated tokens/color.json with 2 additions and 2 removals")
                    + change([(48, "", "\"button-primary\": {"), (50, "-", "  \"dark\": \"#4263EB\","), (50, "+", "  \"dark\": \"#3B5BDB\","),
                              (51, "-", "  \"text-dark\": \"#D0D7F7\""), (51, "+", "  \"text-dark\": \"#FFFFFF\""), (52, "", "},")])
                    + step("Bash(npm run test:contrast)"),
                command: "npm run test:contrast",
                rest: [Paragraph(pieces: [Piece(text: "⎿", style: "2")] + words("24 of 24 button pairs pass WCAG AA", "2")), Paragraph()]
                    + said("Fixed. White text on #3B5BDB has a contrast of 5.7:1 in dark mode. The other buttons already passed."))
        }
        if turn > 1 {
            return Script(
                prompt: "Check the sign-up page for the same loop.",
                title: "Fix the login redirect loop",
                work: said("I'll check the sign-up route the same way.")
                    + step("Read(src/routes/signup.ts)", "Read 52 lines")
                    + said("The sign-up route has the same loop: after a new account it goes to ?next= without a check.")
                    + step("Update(src/routes/signup.ts)", "Updated src/routes/signup.ts with 2 additions and 1 removal")
                    + change([(33, "-", "return res.redirect(next);"), (33, "+", "const target = next.startsWith(\"/signup\") ? \"/\" : next;"),
                              (34, "+", "return res.redirect(target);")])
                    + step("Bash(npm test -- signup)"),
                command: "npm test -- signup",
                rest: [Paragraph(pieces: [Piece(text: "⎿", style: "2")] + words("Tests: 9 passed, 9 total", "2")), Paragraph()]
                    + said("Fixed. A new account now lands on the page it came from, or on the home page."))
        }
        return Script(
            prompt: "After signing in, the login page sends me straight back to itself. Find out why and fix it.",
            title: "Fix the login redirect loop",
            work: said("I'll follow a request from the login form to the page after it.")
                + step("Read(src/routes/login.ts)", "Read 64 lines")
                + step("Read(src/middleware/session.ts)", "Read 41 lines")
                + said("After signing in, the login route goes to the page in ?next=. When the form was opened from the login page itself, that page is /login, so a signed-in visitor lands on the login form again.")
                + step("Update(src/routes/login.ts)", "Updated src/routes/login.ts with 2 additions and 1 removal")
                + change([(27, "", "const next = req.query.next ?? \"/\";"), (28, "-", "return res.redirect(next);"),
                          (28, "+", "const target = next.startsWith(\"/login\") ? \"/\" : next;"), (29, "+", "return res.redirect(target);")])
                + step("Bash(npm test -- login)"),
            command: "npm test -- login",
            rest: [Paragraph(pieces: [Piece(text: "⎿", style: "2")] + words("Tests: 12 passed, 12 total", "2")), Paragraph()]
                + said("Fixed. After signing in you land on the page you came from, or on the home page when that was the login form. The login tests pass."))
    }
    // MARK: A tidy chat's tool calls

    /// A tool call that reaches the network, as Claude Code makes it: `WebFetch` reads its address in the harness's own
    /// process, `Bash` runs its command in a shell.
    struct ToolUse: Sendable {
        let tool: String, input: String
    }
    /// Makes a turn's tool calls one after the other, from `after` seconds on, on a thread of their own, with the
    /// moment a model takes between two of them. They are real, through the chat's proxy, and the app's hook helper is
    /// told of each before and after it, with what Claude Code's PreToolUse and PostToolUse hooks give it, so that the
    /// Network tab says why each connection was made.
    nonisolated static func use(_ calls: [ToolUse], after: Double, session: String) {
        Thread {
            Thread.sleep(forTimeInterval: after)
            for (number, call) in calls.enumerated() {
                if number > 0 { Thread.sleep(forTimeInterval: 2) }
                let id = "toolu_demo_\(session.prefix(8))_\(number + 1)"
                hook("PreToolUse", call, id: id, session: session)
                if call.tool == "WebFetch" { fetch(call.input) } else { run(call.input) }
                hook("PostToolUse", call, id: id, session: session)
            }
        }.start()
    }
    /// Tells the hook helper of a call that failed `times` times with the same error, a second and a half apart, as
    /// Claude Code's PreToolUse and PostToolUseFailure hooks tell of a command that exits with an error. The call is
    /// not made.
    nonisolated static func fail(_ call: ToolUse, error: String, times: Int, session: String) {
        Thread {
            for number in 1...times {
                Thread.sleep(forTimeInterval: 1.5)
                let id = "toolu_demo_\(session.prefix(8))_fail_\(number)"
                hook("PreToolUse", call, id: id, session: session)
                hook("PostToolUseFailure", call, id: id, session: session, error: "Exit code 1\n" + error)
            }
        }.start()
    }
    /// Runs `shellstar-hook claude <event>` as the hooks the app gave the chat would, with Claude Code's payload.
    /// Nothing, in a chat the app gave no hooks.
    nonisolated static func hook(_ event: String, _ call: ToolUse, id: String, session: String, error: String? = nil) {
        guard let helper = ProcessInfo.processInfo.environment["SHELLSTAR_HOOK_HELPER"], FileManager.default.isExecutableFile(atPath: helper) else { return }
        let input: [String: Any] = call.tool == "WebFetch" ? ["url": call.input, "prompt": "What contrast does it ask for?"] : ["command": call.input]
        var payload: [String: Any] = ["session_id": session, "hook_event_name": event, "cwd": FileManager.default.currentDirectoryPath,
                                      "tool_name": call.tool, "tool_input": input, "tool_use_id": id]
        if let error { payload["error"] = error }
        let process = Process(), feed = Pipe()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["claude", event]
        process.standardInput = feed
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        feed.fileHandleForWriting.write(json(payload))
        try? feed.fileHandleForWriting.close()
        process.waitUntilExit()
    }
    /// Reads a page in this process, through the chat's proxy when it has one, as a harness's web tool does.
    nonisolated static func fetch(_ address: String) {
        guard let url = URL(string: address) else { return }
        let configuration = URLSessionConfiguration.ephemeral
        let environment = ProcessInfo.processInfo.environment
        if let proxy = (environment["HTTPS_PROXY"] ?? environment["https_proxy"]).flatMap({ URLComponents(string: $0) }),
           let host = proxy.host, let port = proxy.port {
            configuration.connectionProxyDictionary = ["HTTPSEnable": 1, "HTTPSProxy": host, "HTTPSPort": port]
        }
        let done = DispatchSemaphore(value: 0)
        let session = URLSession(configuration: configuration)
        session.dataTask(with: url) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 30)
        session.invalidateAndCancel()
    }
    /// Runs a command with the chat's variables, as Claude Code's Bash tool does: in a shell of its own, which notes
    /// the folder after it, so that the command runs under the shell.
    nonisolated static func run(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", "eval '" + command.replacingOccurrences(of: "'", with: "'\\''") + "' < /dev/null && pwd -P >| /dev/null"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }

    /// The answer to every message: one of each thing a terminal has to draw.
    func canned(_ characters: Int, _ lines: Int) -> [Paragraph] {
        func each(_ names: String, _ styles: [String]) -> [Piece] {
            zip(names.split(separator: " "), styles).map { Piece(text: String($0), style: $1) }
        }
        let code = ["let answer = \"pretend\"        ", "print(answer)   // every time"].map {
            Paragraph(pieces: [Piece(text: " \($0) ", style: "38;5;223;48;5;236")])
        }
        let address = "https://example.com/pretend-chat"
        return [
            Paragraph(lead: "\u{1B}[38;5;208m●\u{1B}[0m ", pieces: [Piece(text: "Pretend answer \(messages).", style: "1")]
                + words("No model wrote this. You sent \(characters) characters on \(lines) \(lines == 1 ? "line" : "lines").")),
            Paragraph(),
            Paragraph(pieces: words("16 million colours:") + each("red orange yellow green cyan blue violet",
                ["38;2;255;69;58", "38;2;255;159;10", "38;2;255;214;10", "38;2;50;215;75", "38;2;100;210;255", "38;2;10;132;255", "38;2;191;90;242"])),
            Paragraph(pieces: words("256 colours:") + each("196 208 226 46 51 33 129", ["196", "208", "226", "46", "51", "33", "129"].map { "38;5;" + $0 })),
            Paragraph(pieces: words("Styles:") + each("bold faint italic underlined reversed struck", ["1", "2", "3", "4", "7", "9"])),
            Paragraph(pieces: words("Wide: 日本語 한국어 中文 🎉 take two columns each.")),
            Paragraph(),
            remark("```swift"), code[0], code[1], remark("```"),
            Paragraph(),
            Paragraph(pieces: words("An address as text: \(address)")),
            Paragraph(pieces: words("The same as a hyperlink:") + [Piece(text: "the pretend page", style: "4;38;5;39", link: address)]),
            Paragraph(),
        ]
    }
}
