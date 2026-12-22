import Foundation
import Synchronization

/// What the benchmark knows of a harness beyond what chats know: how it is run headless, with its own JSON events
/// and every permission, and what it needs at a small context. The words were tried in the macOS 26 VM on
/// Claude Code 2.1.346, OpenCode 1.19.6 and 2.6.6, Pi 1.10.0, Codex, Qwen Code 0.30.1, Oh My Pi 19.6.1, Goose 1.63.0 and
/// Mistral Vibe 3.2.3, and in the macOS 27 VM on Copilot CLI 1.0.127 and OpenClaw 2026.12.12 (Tests/BenchFixtures
/// has their streams).
struct BenchHarness: Identifiable, Equatable, Sendable {
    let id: String
    /// Whether it takes a limit of turns. The others are bounded by time alone.
    var takesTurns = false
    /// Whether the benchmark starts it with a config of its own on every engine, not through the engine's launcher
    /// or the app's recipes: OpenClaw (see `BenchEngine.openclawStart`).
    var starts: Bool { id == "openclaw" }
    /// Whether it says what it did only as it ends, and then only which tools it used and how many calls it made:
    /// OpenClaw's `agent exec` prints one document at its end. Its steps arrive then, one for each tool.
    var summarizes: Bool { id == "openclaw" }
    /// The folders it keeps of its own in the copy, which are not the run's work: OpenClaw's `.openclaw`, whose `tmp` is
    /// the temporary folder of every command it runs and where it tells the model to put files for itself. What a run
    /// changed leaves them out.
    var scratch: [String] { id == "openclaw" ? [".openclaw"] : [] }

    var name: String { self == .oracle ? "Oracle" : Harness.named(id).name }

    /// The words after `--`: the instruction as one argument, never pasted into a shell's string.
    /// `model` is the model as the harness names it in its own words, such as `omlx/M`. `options` are the options of
    /// its headless command that its version has and not every version does (see `options(_:shell:environment:)`).
    func arguments(prompt: String, model: String, turns: Int, options: Set<String> = []) -> [String] {
        switch id {
        case "claude":
            // The person's MCP servers are left out: they would not reach their network anyway, and they would make
            // one Mac's results unlike another's.
            ["-p", prompt, "--output-format", "stream-json", "--verbose", "--max-turns", String(turns),
             "--no-session-persistence", "--strict-mcp-config", "--dangerously-skip-permissions"]
        case "opencode":
            // Without --auto a question about a permission is answered no.
            ["run", "--format", "json", "--auto", "-m", model, prompt]
        case "pi":
            ["--mode", "json", "--no-session", "--offline", "--no-extensions", prompt]
        case "codex":
            // Codex's own sandbox cannot run inside the benchmark's, which fences it in instead. The model is named
            // after `exec` too: the launch names it before, where not every version of `exec` reads it.
            ["exec", "--json", "-m", model, "--skip-git-repo-check", "--dangerously-bypass-approvals-and-sandbox"]
                + options.intersection(["--ephemeral"]).sorted() + [prompt]
        case "qwen":
            // Headless, Qwen Code asks no question: without yolo a tool that needs a permission is refused.
            ["-p", prompt, "--output-format", "stream-json", "--approval-mode", "yolo", "--max-session-turns", String(turns)]
        case "omp":
            // Its provider is the app's extension, which the launch names; no limit of turns.
            ["-p", prompt, "--mode", "json", "--no-session", "--approval-mode", "yolo"]
        case "goose":
            // `run` is Goose's headless command; the launch then gives it no `session` of its own.
            ["run", "--with-builtin", "developer", "--no-session", "--output-format", "stream-json", "--max-turns", String(turns),
             "-t", prompt]
        case "vibe":
            ["-p", prompt, "--output", "streaming", "--max-turns", String(turns), "--auto-approve"]
        case "copilot":
            // Headless, Copilot CLI asks nothing: without --yolo a tool that needs a permission is refused, and
            // --no-ask-user takes its question form away. The launch names the model; it takes no limit of turns.
            ["-p", prompt, "--output-format", "json", "--yolo", "--no-ask-user"]
        case "openclaw":
            // `agent exec` is its headless command: one turn of its own agent, with no gateway, and its sessions in a
            // temporary folder it removes as it ends. Its config is the run's own (see `BenchEngine.openclawStart`).
            // It prints one JSON document as it ends, and has no limit of turns.
            ["agent", "exec", "--json", "--model", model, "--", prompt]
        default: []
        }
    }

    /// What it is given in its environment beyond what the engine's launch sets. `window` is the model's context window.
    func environment(window: Int?) -> [String: String] {
        switch id {
        case "claude":
            // At a small context Claude Code's default room for a reply does not fit beside its own prompt, and it
            // refuses with "Prompt is too long" (engines-vm.md). A quarter of the window, at most its own default.
            ["CLAUDE_CODE_MAX_OUTPUT_TOKENS": String(min((window ?? 128 * 1024) / 4, 32000))]
        case "opencode":
            // No fetch of models.dev and no update check: neither would get through, and both would cost time.
            ["OPENCODE_DISABLE_MODELS_FETCH": "1", "OPENCODE_DISABLE_AUTOUPDATE": "1"]
        case "goose":
            // Its default, named: every tool call goes ahead without a question. Its key is in its environment, and
            // it asks the Keychain for none.
            ["GOOSE_MODE": "auto", "GOOSE_DISABLE_KEYRING": "1"]
        case "vibe":
            // Its key is in its environment: it asks the Keychain for none of its own providers' (Vibe's own switch,
            // named for its tests and scripts), and sends no usage to Mistral, whichever engine starts it.
            ["VIBE_TEST_DISABLE_KEYRING": "1", "VIBE_ENABLE_TELEMETRY": "false"]
        case "copilot":
            // Its offline mode, which a provider of one's own allows: no GitHub sign-in, telemetry, web tools, GitHub's
            // MCP server or update, none of which would get through. No plugin updates as it starts. Its shell commands
            // get the run's environment as it is, not what a login shell of bash exports on top, which would put back
            // what the run's own variables move.
            ["COPILOT_OFFLINE": "true", "COPILOT_AUTO_UPDATE": "false", "COPILOT_DISABLE_LOGIN_SHELL_ENV": "1"]
        case "openclaw":
            // No update check, no usage statistics and no download of its helper programs: none would get through.
            ["OPENCLAW_NO_AUTO_UPDATE": "1", "DO_NOT_TRACK": "1", "OPENCLAW_OFFLINE": "1"]
        default: [:]
        }
    }

    /// Where it keeps its files, in the run's own home folder, where a harness names that folder only by the variable
    /// named here. Oh My Pi takes its folder by a path that it lays under the account's home folder, `user`, as Pi
    /// does not; its data, state and caches follow it, and the native code it unpacks as it starts goes where its own
    /// variable says. OpenClaw takes the run's folder as its home: its config, logs and plugins are in `.openclaw`
    /// there, and nothing of the person's `~/.openclaw` is read.
    func folders(home: URL, user: String) -> [String: String] {
        switch id {
        case "omp":
            let folder = home.appendingPathComponent("omp")
            return ["PI_CONFIG_DIR": BenchHarness.relative(folder.path, from: user), "PI_NATIVES_DIR": folder.appendingPathComponent("natives").path]
        case "openclaw":
            return ["OPENCLAW_HOME": home.appendingPathComponent("openclaw").path]
        default:
            return [:]
        }
    }
    /// Folders of the run's home that hold only the harness's own program, unpacked as it starts: they are removed
    /// once the run is over, kept or not. Copilot CLI unpacks itself, about 330 MB, into its cache folder whenever
    /// that folder does not have it yet, which a run's never does. OpenCode 2 unpacks its ripgrep and its terminal, 6 MB,
    /// where version 1 has the ripgrep that the run was brought.
    func unpacked(home: URL) -> [URL] {
        switch id {
        case "copilot": [home.appendingPathComponent("cache/copilot/pkg")]
        case "opencode": [home.appendingPathComponent("cache/opencode/bin")]
        default: []
        }
    }
    /// `path` from the folder `base`, with `..` where it leaves it.
    static func relative(_ path: String, from base: String) -> String {
        let to = URL(fileURLWithPath: path).standardizedFileURL.pathComponents, from = URL(fileURLWithPath: base).standardizedFileURL.pathComponents
        var shared = 0
        while shared < min(to.count, from.count), to[shared] == from[shared] { shared += 1 }
        let parts = Array(repeating: "..", count: from.count - shared) + to[shared...]
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }

    /// The harnesses the benchmark runs headless, on every engine: through oMLX's launcher those it has an
    /// integration for, through the app's helper and its recipes the rest, and OpenClaw with a config of the
    /// benchmark's own.
    static let supported: [BenchHarness] = [
        BenchHarness(id: "claude", takesTurns: true),
        BenchHarness(id: "opencode"),
        BenchHarness(id: "pi"),
        BenchHarness(id: "codex"),
        BenchHarness(id: "qwen", takesTurns: true),
        BenchHarness(id: "omp"),
        BenchHarness(id: "goose", takesTurns: true),
        BenchHarness(id: "vibe", takesTurns: true),
        BenchHarness(id: "copilot"),
        BenchHarness(id: "openclaw"),
    ]

    /// The options of a harness's headless command that only some versions have, as its help lists them: Codex's
    /// `--ephemeral`, which keeps no session file, and OpenCode's `--server`, which version 2 has (see `served`). Asked
    /// outside the sandbox: Codex once, OpenCode before each run, as one that was updated since could not run otherwise.
    /// Its last answer stands where it gives none.
    @concurrent static func options(_ id: String, shell: ChatShell, environment: [String: String], program: String? = nil) async -> Set<String> {
        let command: String, option: String, program = program ?? id
        switch id {
        case "codex": (command, option) = ("exec", "--ephemeral")
        case "opencode": (command, option) = ("run", "--server")
        default: return []
        }
        let known = asked.withLock { $0[program] }
        if let known, id == "codex" { return known }
        guard let help = await BenchProcess.output([shell.path] + shell.arguments([program, command, "--help"]), environment: environment,
                                                   patience: .seconds(20)) else { return known ?? [] }
        let found: Set<String> = help.contains(option + " ") ? [option] : []
        asked.withLock { $0[program] = found }
        return found
    }
    private static let asked = Mutex<[String: Set<String>]>([:])

    /// The start of OpenCode 2 in a run. Its `run` is only the client of a server, which does the work and which it starts
    /// on a port that nobody knows before: the run's sandbox opens the engine's port alone, and `run` then ends within a
    /// second on "Transport: EPERM". So the run starts that server itself, on `port`, which its sandbox opens too, waits
    /// for it and names it to `run`, with a password made for the one run, and ends it as `run` ends. Both start with
    /// `launch`, which gives OpenCode its provider. zsh, for its lists of words; it reads no file of the person's.
    static func served(_ launch: [String], _ words: [String], port: Int) -> [String] {
        ["/bin/zsh", "-f", "-c", """
        port=$1 launch=("${@:3:$2}"); shift $((2 + $2))
        "${launch[@]}" serve --port $port > /dev/null & server=$!
        until /usr/bin/nc -z 127.0.0.1 $port 2> /dev/null; do
          kill -0 $server 2> /dev/null || { wait $server; exit $(( $? ? $? : 1 )) }
          /bin/sleep 0.05
        done
        "${launch[@]}" "$@"; ended=$?
        kill $server 2> /dev/null; wait $server 2> /dev/null
        exit $ended
        """, "opencode", String(port), String(launch.count)] + launch
            + words.prefix(1) + ["--server", "http://127.0.0.1:\(port)"] + words.dropFirst()
    }
    /// The variable both ends of that server read its password from.
    static let serverPassword = "OPENCODE_PASSWORD"

    static func named(_ id: String) -> BenchHarness? { supported.first { $0.id == id } }
    /// Not a harness: the checks' stand-in that solves each task with its reference solution and runs its visible
    /// tests, through the same sandboxes, toolchain settings and verifier as a harness. See `BenchRunner.oracle`.
    static let oracle = BenchHarness(id: "oracle")
    /// One line of the oracle's stream.
    static func oracleEvent(_ event: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
    /// Why harnesses that chats can use are not in the benchmark, as the window says it under its list: a sentence for
    /// each reason, one to a line, the harnesses that share one named together. Empty for none.
    ///
    /// Hermes Agent 1.0.4 answers even `hermes chat -q --oneshot` through its gateway, and runs its tools there. On macOS
    /// the gateway is a one-off launchd job (`com.nousresearch.hermes.runtime.*`, through `osascript`), so its tools run
    /// outside the sandbox the run was started in. Inside the sandbox launchd refuses the job; the gateway Hermes then
    /// starts as its own child can't open its control socket, a Unix socket in its home; and the client would reach the
    /// gateway on a loopback port the gateway picks, which the sandbox closes. A port nobody knows in advance can be let
    /// through only with every port on the Mac, the engine's own included. The others have no headless start of the
    /// app's yet.
    static func reason(_ ids: [String]) -> String {
        var lines: [String] = [], waiting: [String] = []
        for id in ids {
            let name = Harness.named(id).name
            switch id {
            case "hermes":
                lines.append("\(name) is not in the benchmark: it runs its tools in a separate background service, outside the benchmark's sandbox.")
            default:
                waiting.append(name)
            }
        }
        if !waiting.isEmpty {
            let one = waiting.count == 1
            lines.append(BenchAdvisor.list(waiting) + (one ? " is" : " are") + " not in the benchmark yet: the app can't start "
                         + (one ? "it" : "them") + " headless.")
        }
        return lines.joined(separator: "\n")
    }
}

/// A harness's warm-up: its time and the prompt it sends before any task, at this model, on this Mac.
struct BenchColdStart: Equatable, Sendable, Codable {
    var harness: String
    var seconds: Double?
    /// The first request's prompt: the harness's system prompt and tools.
    var promptTokens: Int?
    var requests: Int?
    /// Seconds the engine spent reading prompts.
    var prefill: Double?
    var ok = false
    var error: String?
    /// Whether it failed for want of the engine or the harness, not by the harness's fault.
    var setup = false
    /// True where the harness's tasks on this model were not run because of it: `error` says why. Nil where they were.
    var leftOut: Bool? = nil

    static let prompt = "Reply with OK."
    /// What `error` says of one that ran past its time.
    static let late = "Ran out of time."
    /// Seconds a warm-up has, before Patience: loading a large model and reading a long system prompt take a while.
    static let timeout = 600.0
}

/// How a run ended, from the hidden tests and the harness's own stream.
enum BenchOutcome: String, Equatable, Sendable, Codable, CaseIterable {
    case passed, failed, timeout, crashed, memory, infra
    /// The harness's own failure before it asked the model anything: it could not start, or it ended before its first
    /// request. It counts as a failed run, as it is what a person would get.
    case unstarted

    var title: String {
        switch self {
        case .passed: "Passed"
        case .failed: "Failed"
        case .timeout: "Timed Out"
        case .crashed: "Crashed"
        case .memory: "Out of Memory"
        case .infra: "Setup Problem"
        case .unstarted: "Didn't Start"
        }
    }
    /// Setup problems, the infrastructure's failures, say nothing about the harness: the engine or the proxy did not
    /// answer, the model was not there, or the app's sandbox did not start. They are left out of every rate, and run
    /// once more. A harness that failed by itself, before its first request too, counts.
    var counts: Bool { self != .infra }
    /// Whether the harness failed by itself: it crashed, or it did not start.
    var crash: Bool { self == .crashed || self == .unstarted }
}

/// The hidden tests' word on a run.
struct BenchVerdict: Equatable, Sendable, Codable {
    /// One group of the hidden tests, as `GROUP target: 7/8` said it.
    struct Group: Equatable, Sendable, Codable {
        var name: String
        var tests: Int
        var total: Int
        var complete: Bool { tests == total }
    }

    /// How one hidden test ended, as the verifier's channel said it: `TEST target failed test_x.Case.test_y`.
    struct Test: Equatable, Sendable, Codable {
        enum Status: String, Equatable, Sendable, Codable {
            case passed, failed, error, skipped
            /// It never said how it ended: its process stopped early, or its file did not build.
            case missing
            /// It passed or failed, but its process's exit status said the opposite, so neither is believed.
            case ungradeable
        }
        /// `target` or `keep`; nil for tests without groups.
        var group: String?
        var status: Status
        var id: String
        /// As SWE-bench grades it: a test of `keep` counts when it passed or was skipped, any other only when it
        /// passed.
        var counts: Bool { status == .passed || (status == .skipped && group == "keep") }
    }
    /// How far the work solved the task, as SWE-bench says it.
    enum Resolution: String, Equatable, Sendable, Codable {
        /// Every test counts.
        case full
        /// Some of the target tests count, and every keep test does.
        case partial
        case no
    }

    var passed = false
    /// Tests that passed, of all.
    var tests: Int?
    var total: Int?
    var editedTests = false
    var seconds = 0.0
    var timedOut = false
    var problem: String?
    /// The groups, in the order the tests printed them: `target` and `keep`. Nil for tests that print one score.
    var groups: [Group]?
    /// Each test, from the verifier's channel. Nil for tests that print their score on standard output, and for
    /// runs scored before there was a channel.
    var results: [Test]?
    var resolution: Resolution?
    /// Why the tests' word can't be believed: a test said twice, one the hidden tests do not have, the testing
    /// framework changed while it ran. Nothing counted then.
    var tampered: String?
    /// Seconds the reference solution's hidden tests took on this Mac, measured because the run's own ran out of time.
    /// Nil where they did not, and where the reference's did not pass in time either.
    var reference: Double?
    /// True when the work could not be checked: its hidden tests ran out of time, and the reference solution did not get
    /// through them either, so it was the Mac and not the work. Such a run is not counted. Nil otherwise.
    var unchecked: Bool?
    var score: Double? {
        guard let tests, let total, total > 0 else { return nil }
        return Double(tests) / Double(total)
    }
    func group(_ name: String) -> Group? { groups?.first { $0.name == name } }

    /// The last `SCORE: a/b` line a test script printed.
    static func score(_ text: String) -> (Int, Int)? {
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            let words = line.trimmingCharacters(in: .whitespaces)
            guard words.hasPrefix("SCORE: ") else { continue }
            let parts = words.dropFirst(7).split(separator: "/")
            if parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]), a >= 0, b >= a { return (a, b) }
        }
        return nil
    }

    /// The `GROUP name: a/b` lines a test script printed before its score, in their order. A group said twice
    /// counts as it was said last. Empty when there are none.
    static func groups(_ text: String) -> [Group] {
        var found: [Group] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.trimmingCharacters(in: .whitespaces)
            guard words.hasPrefix("GROUP "), let colon = words.firstIndex(of: ":") else { continue }
            let name = String(words[words.index(words.startIndex, offsetBy: 6) ..< colon])
            let parts = words[words.index(after: colon)...].trimmingCharacters(in: .whitespaces).split(separator: "/")
            guard BenchSuite.name(name), parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]), a >= 0, b >= a else { continue }
            let group = Group(name: name, tests: a, total: b)
            if let index = found.firstIndex(where: { $0.name == name }) { found[index] = group } else { found.append(group) }
        }
        return found
    }

    /// The `TEST <group> <status> <id>` lines of the verifier's channel, in their order. The group is `-` for
    /// tests without groups.
    static func results(_ text: String) -> [Test] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
            guard words.count == 4, words[0] == "TEST", let status = Test.Status(rawValue: String(words[2])), !words[3].isEmpty else { return nil }
            return Test(group: words[1] == "-" ? nil : String(words[1]), status: status, id: String(words[3]))
        }
    }
    /// The last `RESOLUTION FULL`, `PARTIAL` or `NO` line.
    static func resolution(_ text: String) -> Resolution? {
        for line in text.split(whereSeparator: \.isNewline).reversed() where line.hasPrefix("RESOLUTION ") {
            if let resolution = Resolution(rawValue: line.dropFirst(11).trimmingCharacters(in: .whitespaces).lowercased()) { return resolution }
        }
        return nil
    }
    /// A reason cut to a length that a line of the run's detail can show.
    static func short(_ text: String, _ length: Int = 300) -> String {
        text.count > length ? String(text.prefix(length)) + "…" : text
    }
    /// What the `TAMPERED <why>` lines say, together; nil when there are none.
    static func tampered(_ text: String) -> String? {
        let reasons = text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("TAMPERED") }
            .map { $0.dropFirst(8).trimmingCharacters(in: .whitespaces) }
        guard !reasons.isEmpty else { return nil }
        let joined = reasons.filter { !$0.isEmpty }.joined(separator: "; ")
        return joined.isEmpty ? "the tests did not say how" : joined
    }

    /// Whether the tests' output is a pass: the score is whole and so is every group, and every group the task
    /// names was said. Output without groups passes on its score alone, as it always has.
    static func complete(tests: Int?, total: Int?, groups: [Group], named: [String]) -> Bool {
        guard let tests, let total, total > 0, tests == total else { return false }
        return groups.allSatisfy(\.complete) && named.allSatisfy { name in groups.contains { $0.name == name } }
    }
}

/// Memory while a run worked: peaks, and the worst pressure macOS reported.
struct BenchMemory: Equatable, Sendable, Codable {
    /// What the engine's models took, at most. Nil when the engine does not say.
    var modelPeak: Int?
    /// The harness and everything it started, together.
    var harnessPeak: Int?
    /// The Mac's memory in use.
    var macPeak: Int?
    var pressure = "normal"
    /// How much the swap grew, in bytes.
    var swapGrowth: Int?
}

/// Where a run's files are, for its detail: Show in Finder and Open Event Log.
struct BenchFiles: Equatable, Sendable, Codable {
    var folder: String
    var events: String
    var errors: String
    var verify: String
}

/// One run: one task, one harness, one repeat. Figures a harness or the engine does not give are nil, never 0.
struct BenchRun: Equatable, Sendable, Codable, Identifiable {
    var task: String
    var harness: String
    var `repeat`: Int
    /// Its place in the run's order, from 1.
    var order: Int
    var outcome: BenchOutcome
    var verdict: BenchVerdict
    /// Seconds from start to end, and to the first reply.
    var wall: Double
    var firstReply: Double?
    /// The count of the requests the run made of the model: the authority on tokens and model time. The benchmark's
    /// proxy's, or where runs reach the engine directly, the engine's own.
    var server: BenchUsage?
    /// What the harness said, the cross-check.
    var reported: BenchTokens
    var firstPrompt: Int?
    var largestPrompt: Int?
    var tools: BenchTools
    var retries: Int
    var compactions: Int
    var turns: Int?
    var stop: String?
    var error: String?
    var exit: Int32
    /// Which limit ended it, if one did: "time" or "turns".
    var limit: String?
    var memory: BenchMemory
    var thermal: String
    /// Whether the engine served requests during the run that the harness did not make.
    var contended: Bool
    var diff: BenchDiff?
    var files: BenchFiles
    var steps: [BenchStep]
    var nonce: String
    var started: Date

    // Schema 2. Every field is optional: a result of schema 1 reads as it did, with each of them nil.
    /// The model it ran on. Nil in a result of schema 1, where every run's is `setup.model`.
    var model: String?
    /// How it ran the visible tests. Nil where the task names no test commands.
    var testUse: BenchTestUse?
    /// Tests of the hidden `keep` group that failed after the run: what worked before and was broken. Nil where the
    /// task has no `keep` group. A run that broke the build has `verdict.tests == 0`.
    var regression: Int?
    /// Lines it added that leave code out, such as "// ... rest of the file unchanged".
    var elided: Int?
    /// Times it made the same tool call three times in a row.
    var loops: Int?
    /// Which files it changed, against those the reference changes. Nil where the task names none.
    var scope: BenchScope?
    /// Seconds from the start to the first state of its work that the hidden tests pass. Nil where not measured.
    var solvedAt: Double?
    /// The distinct sampling settings its requests for a model's reply asked for, the most asked first, each with how
    /// many asked for it. Nil where the proxy did not see its requests, as in a result from before it read them.
    var sampling: [BenchSampling]?
    /// "battery" when the Mac ran on its battery at the run's start or end, else "ac". Nil where not recorded.
    var power: String?
    /// The harness's version and the engine's when it ran, which may not be those the result began with: harnesses
    /// update themselves. Nil where they were not known, and in a result from before runs kept their own.
    var version: String?
    var engineVersion: String?
    /// The tokens after which its last reply was cut off, by the limit the harness asked for. Nil where it was not cut off,
    /// or is not known: `BenchStats.cutOff` reads a result from before it was kept.
    var cut: Int?
    /// The reasoning effort most of its requests asked for, in the harness's word. Nil where they named none, so that the
    /// model's own applied (`BenchSetup.effort`), and where it wasn't recorded.
    var effort: String?

    var id: String { "\(task)/\(harness)/\(self.repeat)" }
    var score: Double? { verdict.score }
    /// Seconds in the model, reading and writing, from the engine's count. Requests that overlap count each,
    /// so this can be more than the run took.
    var modelSeconds: Double? { server.map { $0.prefill + $0.generation } }
}

/// How a run used the visible tests: the commands that match its task's `testCommands`.
struct BenchTestUse: Equatable, Sendable, Codable {
    /// Times it ran them.
    var runs = 0
    /// Whether the last run of them exited 0. Nil when it never ran them, or its stream does not say.
    var endedGreen: Bool?
    /// Whether it finished of itself, saying it was done, while the last run of them failed.
    var doneWhileRed = false
    /// The task asks for a test that fails on the code as it is, so its tests ending red is what it should do: such a
    /// run is left out of who ended green and who said it was done while red. Nil in a result from before it was kept.
    var aimsRed: Bool?
}

/// A run's changed files, against the task's `expectedFiles`. Paths are relative to the repository.
struct BenchScope: Equatable, Sendable, Codable {
    /// Expected files it changed.
    var hit: [String] = []
    /// Expected files it left alone.
    var missed: [String] = []
    /// Files it changed that are neither expected nor tests.
    var outside: [String] = []
    /// Test files it added or changed: a good habit, counted apart.
    var tests: [String] = []

    init(hit: [String] = [], missed: [String] = [], outside: [String] = [], tests: [String] = []) {
        self.hit = hit
        self.missed = missed
        self.outside = outside
        self.tests = tests
    }
    /// The files a run changed, sorted against those the reference changes. What tools make as they run, such as
    /// `__pycache__`, `node_modules` or a report the task's script writes to `out/`, is no change of the run's own.
    init(changed: [String], expected: [String]) {
        let changed = changed.filter { expected.contains($0) || !Self.made($0) }
        hit = expected.filter(changed.contains)
        missed = expected.filter { !changed.contains($0) }
        for path in changed where !expected.contains(path) {
            if Self.test(path) { tests.append(path) } else { outside.append(path) }
        }
    }
    /// Folders that tools fill as they build and run.
    static let generated: Set<String> = ["__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", "node_modules", "target",
                                         "dist", "build", "out", ".venv", "venv", ".cache", "coverage", ".nyc_output", ".build"]
    static func made(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return parts.dropLast().contains { generated.contains(String($0)) } || parts.last == ".DS_Store"
            || path.hasSuffix(".pyc")
    }
    /// Whether a path is a test: in a test folder, or named as tests are in Python, JavaScript, Go, Rust and Swift.
    static func test(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        guard let name = parts.last?.lowercased() else { return false }
        if parts.dropLast().contains(where: { ["test", "tests", "__tests__", "spec", "specs", "testdata"].contains($0.lowercased()) }) { return true }
        return (name.hasPrefix("test_") && name.hasSuffix(".py")) || name.hasSuffix("_test.py") || name.hasSuffix("_test.go")
            || name.contains(".test.") || name.contains(".spec.") || name.hasSuffix("tests.swift") || name.hasSuffix("test.swift")
            || name.hasSuffix("_test.rs")
    }
}

/// The figures of a run that is under way, for the window's live view.
struct BenchLive: Equatable, Sendable {
    var elapsed = 0.0
    var steps: [BenchStep] = []
    var calls: Int?
    var harnessMemory: Int?
}

/// Reads what a harness prints while it runs: drops the events that only repeat, writes the rest to the run's log,
/// and hands every line to the harness's parser, stamped with when it came.
final class BenchStream: Sendable {
    private let state: Mutex<(parser: BenchParser, partial: Data)>
    private let ended = Mutex(false)
    private let stopping = Mutex(false)
    private let descriptor: Int32
    private let log: FileHandle?
    private let clock: BenchClock
    private let began: Duration

    init(harness: String, tests: [String] = [], folder: String? = nil, reading descriptor: Int32, log: URL, clock: BenchClock = .awake) {
        state = Mutex((BenchParser(harness: harness, tests: tests, folder: folder), Data()))
        self.descriptor = descriptor
        fm.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        self.log = FileHandle(forWritingAtPath: log.path)
        self.clock = clock
        began = clock.now()
        let flags = fcntl(descriptor, F_GETFL)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        Thread.detachNewThread { [self] in loop() }
    }

    var trace: BenchTrace { state.withLock { $0.parser.trace } }

    private func loop() {
        var buffer = [UInt8](repeating: 0, count: 65536)
        var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        while true {
            let ready = poll(&poller, 1, 200)
            if ready < 0 && errno != EINTR { break }
            if ready == 0 {
                if stopping.withLock({ $0 }) { break }
                continue
            }
            let count = read(descriptor, &buffer, buffer.count)
            if count == 0 { break }
            if count < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                break
            }
            take(Data(buffer[0 ..< count]))
        }
        take(nil)
        close(descriptor)
        try? log?.close()
        ended.withLock { $0 = true }
    }

    private func take(_ chunk: Data?) {
        let seconds = clock.seconds(since: began)
        var kept = Data()
        state.withLock { state in
            if let chunk { state.partial.append(chunk) } else if !state.partial.isEmpty { state.partial.append(10) }
            while let end = state.partial.firstIndex(of: 10) {
                let line = state.partial[state.partial.startIndex ..< end]
                state.partial.removeSubrange(state.partial.startIndex ... end)
                let text = String(decoding: line, as: UTF8.self)[...]
                if BenchParser.repeats(text) { continue }
                kept.append(line)
                kept.append(10)
                state.parser.feed(text, at: seconds)
            }
            // A line that never ends is not held for ever: past a few megabytes it is let go.
            if state.partial.count > 8 << 20 { state.partial.removeAll() }
        }
        if !kept.isEmpty { try? log?.write(contentsOf: kept) }
    }

    /// Waits for the end of the output: the harness and everything that held it open have gone. After `patience`
    /// it stops reading, whatever is left.
    @concurrent func finish(patience: Duration = .seconds(3)) async -> BenchTrace {
        let clock = ContinuousClock(), began = clock.now
        while !ended.withLock({ $0 }) {
            if clock.now - began >= patience { stopping.withLock { $0 = true } }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return state.withLock { $0.parser.finished() }
    }
}

/// The highest figures seen while a run works.
final class BenchPeaks: Sendable {
    private let values = Mutex(BenchMemory())
    private let heat = Mutex("nominal")
    private let swapStart: UInt64?
    init() { swapStart = BenchProcess.swap() }

    func sample(harness: UInt64?, mac: UInt64?, pressure: MemoryPressure) {
        values.withLock { memory in
            if let harness { memory.harnessPeak = max(memory.harnessPeak ?? 0, Int(clamping: harness)) }
            if let mac { memory.macPeak = max(memory.macPeak ?? 0, Int(clamping: mac)) }
            let order: [String] = ["normal", "warning", "critical"]
            let now = pressure == .critical ? "critical" : pressure == .warning ? "warning" : "normal"
            if (order.firstIndex(of: now) ?? 0) > (order.firstIndex(of: memory.pressure) ?? 0) { memory.pressure = now }
        }
    }
    /// The Mac's thermal state. The worst one counts: a run that was slowed down halfway may end on a cool Mac.
    func thermal(_ state: String) {
        let order = ["nominal", "fair", "serious", "critical"]
        heat.withLock { if (order.firstIndex(of: state) ?? 0) > (order.firstIndex(of: $0) ?? 0) { $0 = state } }
    }
    var thermal: String { heat.withLock { $0 } }
    func model(_ bytes: Int?) {
        guard let bytes else { return }
        values.withLock { $0.modelPeak = max($0.modelPeak ?? 0, bytes) }
    }
    var memory: BenchMemory {
        var result = values.withLock { $0 }
        if let start = swapStart, let now = BenchProcess.swap() { result.swapGrowth = now > start ? Int(now - start) : 0 }
        return result
    }
    var harness: Int? { values.withLock { $0.harnessPeak } }
}

/// Runs one cell: copies the task, starts the harness in the sandbox through the engine, watches it, ends it at its
/// time, scores the work with the hidden tests, and puts it all into one `BenchRun`.
struct BenchRunner: Sendable {
    var engine: BenchEngine
    var shell = ChatShell.account
    var environment = env
    var root = BenchSandbox.root
    /// The folders whose contents a run must not read: the suites, with their hidden tests and solutions.
    var hidden: [URL] = BenchSuite.shipped.map { [$0] } ?? []
    var git: String? = Git.tool()
    var keeping = BenchSandbox.Keeping.week
    /// How long the engine's count must hold still after a run before it is read.
    var settle = BenchLedger.still
    /// Seconds a harness has to end of itself once the proxy has refused a request past its run's limit of turns.
    var grace = 30.0
    /// What a run's time and its limit are measured by. Checks give it a clock of their own, as they do the Mac's heat.
    var clock = BenchClock.awake
    var heat: @Sendable () -> String = { BenchRunner.thermal() }
    /// The options of a harness's headless command that its installed version has. Checks give it a stand-in.
    var options: @Sendable (_ harness: String, _ shell: ChatShell, _ environment: [String: String]) async -> Set<String> = {
        await BenchHarness.options($0, shell: $1, environment: $2)
    }

    /// Takes what a run left that its figures don't say, once it is scored. The coordinator keeps it beside the result.
    var notes: (@Sendable (BenchNotes, BenchRun) -> Void)?

    /// One cell to run.
    struct Cell: Sendable, Equatable {
        var run: String
        var task: BenchTask
        var harness: BenchHarness
        var model: String
        /// The model's context window, for the harness's needs at a small one.
        var window: Int?
        var `repeat` = 1
        var order = 1
        /// The time limit's multiplier.
        var patience = 1.0
        var nonce = BenchTask.nonce()
    }

    /// What came of starting a harness and watching it to its end.
    struct Execution: Sendable {
        var ending: BenchProcess.Ending
        var trace: BenchTrace
        var wall: Double
        var memory: BenchMemory
        var server: BenchUsage?
        /// What it wrote to its error output.
        var errors: String
        /// The requests the proxy forwarded for it, the oldest first. Empty when it reached the engine directly.
        var requests: [BenchProxy.Record] = []
        /// The requests the engine served meanwhile by its own count, whoever made them. Nil where it keeps none.
        var served: Int?
        /// The program that started the harness: the engine's launcher, or the app's helper. Nil for the oracle.
        var launcher: String? = nil
        /// The worst thermal state of the Mac while it ran.
        var thermal = "nominal"
    }

    /// Starts a harness in its cell's copy, inside the sandbox, and watches it until it ends or its time is up.
    /// The proxy's count is the run's own requests; without the proxy the engine's is taken before and, once it holds
    /// still, after. A problem before the start is thrown.
    /// `tests` are the task's `testCommands`, which mark a run of the visible tests in its steps.
    /// `budget` is the run's limit of requests for a model's reply, which the proxy keeps for every harness alike; nil
    /// for none, as for a warm-up. `rules`: more of the sandbox, for a task that needs it (`BenchSandbox.swift`). A harness that goes on past it is ended `grace` seconds after the first refusal.
    @concurrent func execute(harness: BenchHarness, model: String, window: Int?, folders: BenchSandbox.Cell, prompt: String,
                             turns: Int, budget: Int? = nil, limit: Duration, tests: [String] = [], rules: [String] = [], stop: @escaping @Sendable () -> Bool,
                             live: @escaping @Sendable (BenchLive) -> Void) async throws -> Execution {
        guard let launch = engine.launch(harness.id, model) else { throw Problem("\(engine.name) can't start \(harness.name).") }
        let outside = engine.outside(harness.id)
        // What the engine's launcher writes outside the run is put back as it was once the run is over.
        let kept = BenchRunner.keep(outside.files)
        defer { BenchRunner.restore(kept) }
        try BenchSandbox.makeFolders(folders)
        BenchSandbox.bring(harness.id, to: folders)
        var values = agentEnvironment(folders)
        values.merge(outside.environment) { $1 }
        values.merge(harness.environment(window: window)) { $1 }
        values.merge(harness.folders(home: folders.home, user: values["HOME"] ?? NSHomeDirectory())) { $1 }
        let start = await engine.prepare(harness.id, model, window, folders, values)
        values.merge(start.environment) { $1 }
        let options = await self.options(harness.id, shell, values)
        let words = harness.arguments(prompt: prompt, model: engine.reference(harness.id, model), turns: turns, options: options)
        // OpenCode 2 works through a server, which gets a port of the run's own.
        let served = options.contains("--server") ? try BenchProxy.freePort() : nil
        if served != nil { values[BenchHarness.serverPassword] = UUID().uuidString }
        try BenchSandbox.agentProfile(cell: folders, port: engine.port, own: served,
                                      hidden: hidden + engine.secrets.map { URL(fileURLWithPath: $0) }, outside: outside.files, root: root, with: BenchSandbox.helpers + rules)
            .write(to: folders.profile, atomically: true, encoding: .utf8)
        let begin = launch + start.words, inside = served.map { BenchHarness.served(begin, words, port: $0) } ?? begin + words
        let command = [shell.path] + shell.arguments([BenchSandbox.sandbox, "-f", folders.profile.path] + inside)

        // The run's budget, counted from here: the proxy refuses its requests for a reply past the task's limit of turns.
        let proxy = engine.proxy
        proxy?.limit(turns: budget)
        defer { proxy?.limit(turns: nil) }
        // The engine's count before, from the start of this hour, so that a run that crosses into the next is whole.
        let started = Date()
        let before = engine.usage(started), counted = engine.count?(started)
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { throw Problem("Can't make a pipe.") }
        _ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
        let errors = open(folders.errors.path, O_CREAT | O_WRONLY | O_TRUNC | O_CLOEXEC, 0o600)
        let process: BenchProcess.Started
        do {
            process = try BenchProcess.spawn(command, environment: values, directory: folders.work.path, output: ends[1], errors: errors)
        } catch {
            close(ends[0]); close(ends[1]); close(errors)
            throw error
        }
        close(ends[1])
        close(errors)
        let stream = BenchStream(harness: harness.id, tests: tests, folder: folders.work.path, reading: ends[0], log: folders.events, clock: clock)
        let peaks = BenchPeaks()
        let clock = clock, began = clock.now()
        peaks.thermal(heat())
        // The model's memory is asked of the engine over HTTP, every two seconds, beside the run.
        let engine = engine
        let watch = Task {
            while !Task.isCancelled {
                peaks.model(await engine.memory())
                try? await Task.sleep(for: .seconds(2))
            }
        }
        let ending = await BenchProcess.wait(process, limit: limit, clock: clock, stop: stop, tick: { [heat] in
            peaks.sample(harness: BenchProcess.footprint(of: process), mac: LoadReader.used(), pressure: LoadReader.pressure())
            peaks.thermal(heat())
            let trace = stream.trace
            let seconds = clock.now() - began
            live(BenchLive(elapsed: Double(seconds.components.seconds), steps: Array(trace.steps.suffix(12)),
                           calls: trace.reported.calls, harnessMemory: peaks.harness))
        }, spent: { [grace] in
            // Refused past its limit, a harness ends of itself at once; one that goes on asking is ended.
            guard let refused = proxy?.budget.exhausted else { return false }
            return Date().timeIntervalSince(refused) > grace
        })
        // The harness's own time: not what the app then takes to end what it left behind, which grows on a busy Mac.
        let wall = (ending.at ?? clock.now()) - began
        peaks.thermal(heat())
        watch.cancel()
        let trace = await stream.finish()
        BenchSandbox.settle(folders)
        BenchSandbox.removeUnpacked(harness.unpacked(home: folders.home), home: folders.home)
        var result = Execution(ending: ending, trace: trace, wall: Self.seconds(wall), memory: peaks.memory, server: nil,
                               errors: (try? String(contentsOf: folders.errors, encoding: .utf8)) ?? "",
                               launcher: Self.launcher(launch, of: harness.id), thermal: peaks.thermal)
        if let proxy = engine.proxy {
            // A reply's usage comes in its last events: the requests under way are let finish first.
            await proxy.settled()
            result.requests = proxy.records(since: started)
            BenchRunner.write(result.requests, to: folders.requests)
            if !ending.stopped, let before, let after = engine.usage(started) { result.server = after - before }
        } else if !ending.stopped, let before, let after = await BenchLedger.settled({ engine.usage(started) }, still: settle) {
            // The engine writes its count every few seconds: it is read again once it holds still.
            result.server = after - before
        }
        if !ending.stopped, let counted, let count = engine.count, let after = await BenchLedger.settled({ count(started) }, still: settle) {
            result.served = (after - counted).requests
        }
        return result
    }

    /// What everything a run starts is given: the account's environment without what belongs to another app or
    /// terminal, no colours, and the run's own folders and toolchain settings.
    func agentEnvironment(_ folders: BenchSandbox.Cell) -> [String: String] {
        var values = environment.filter { key, _ in
            !ChatEnvironment.foreign.contains(key) && !ChatEnvironment.foreignPrefixes.contains(where: key.hasPrefix)
        }
        values["TERM"] = "dumb"
        values["NO_COLOR"] = "1"
        if (values["LANG"] ?? "").isEmpty && (values["LC_ALL"] ?? "").isEmpty { values["LANG"] = "en_US.UTF-8" }
        values.merge(BenchSandbox.environment(folders)) { $1 }
        return values
    }

    /// The oracle's run: no harness and no model. The task's reference solution is laid over the copy, outside the
    /// sandbox, which keeps the suites out of a run's reach; then the visible tests run in the copy inside the
    /// agent's sandbox, offline, with the run's own toolchain settings, as a harness would run them. Its steps are a
    /// harness's: the edit, and the test run with its exit status.
    @concurrent func oracle(task: BenchTask, folders: BenchSandbox.Cell, limit: Duration) async throws -> Execution {
        try BenchSandbox.makeFolders(folders)
        try BenchSandbox.agentProfile(cell: folders, port: nil, hidden: hidden, root: root).write(to: folders.profile, atomically: true, encoding: .utf8)
        let files = try BenchSandbox.overlay(task.solution, on: folders.work, root: root)
        var parser = BenchParser(harness: BenchHarness.oracle.id, tests: task.testCommands ?? [])
        var events: [String] = []
        let began = clock.now()
        func say(_ event: [String: Any]) {
            let line = BenchHarness.oracleEvent(event)
            events.append(line)
            parser.feed(line[...], at: clock.seconds(since: began))
        }
        say(["type": "edit", "files": files])
        var ending = BenchProcess.Ending(status: 0), errors = ""
        if let check = task.check() {
            say(["type": "run", "command": check])
            let command = [shell.path] + shell.arguments([BenchSandbox.sandbox, "-f", folders.profile.path, "/bin/sh", "-c", check])
            guard let result = await BenchProcess.run(command, environment: agentEnvironment(folders), directory: folders.work.path,
                                                      patience: limit) else { throw Problem("Can't run the visible tests.") }
            ending = result.ending
            errors = result.output + (result.errors.isEmpty ? "" : "\n--- stderr ---\n" + result.errors)
            say(["type": "exit", "status": Int(ending.status)])
        }
        say(["type": "end"])
        try? Data((events.joined(separator: "\n") + "\n").utf8).write(to: folders.events)
        try? Data(errors.utf8).write(to: folders.errors)
        // What the tests printed is the record of the run, not a complaint: it is not handed on as errors.
        return Execution(ending: ending, trace: parser.finished(), wall: clock.seconds(since: began), memory: BenchMemory(),
                         server: nil, errors: "")
    }

    /// The proxy's records of a run, a line of JSON each. No header, key or body is in them.
    static func write(_ records: [BenchProxy.Record], to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let lines = records.compactMap { try? encoder.encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        try? Data((lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")).utf8).write(to: url, options: .atomic)
    }

    /// The files as they are before a run: their bytes, or nil for one that is not there. Their folder is made, since
    /// the run may not make it.
    static func keep(_ files: [String]) -> [(path: String, data: Data?)] {
        files.map { path in
            try? fm.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
            return (path, fm.fileExists(atPath: path) ? try? Data(contentsOf: URL(fileURLWithPath: path)) : nil)
        }
    }
    /// Puts each file back as `keep` found it: a file that was not there goes again.
    static func restore(_ kept: [(path: String, data: Data?)]) {
        for (path, data) in kept {
            let url = URL(fileURLWithPath: path)
            if let data {
                if (try? Data(contentsOf: url)) != data { try? data.write(to: url, options: .atomic) }
            } else {
                try? fm.removeItem(at: url)
            }
        }
    }

    @concurrent func run(_ cell: Cell, stop: @escaping @Sendable () -> Bool = { false },
                         live: @escaping @Sendable (BenchLive) -> Void = { _ in }) async -> BenchRun {
        let folders = BenchSandbox.Cell(run: cell.run, task: cell.task.id, harness: cell.harness.id, repeat: cell.repeat, root: root)
        var record = BenchRun(task: cell.task.id, harness: cell.harness.id, repeat: cell.repeat, order: cell.order, outcome: .infra,
                              verdict: BenchVerdict(), wall: 0, reported: BenchTokens(), tools: BenchTools(), retries: 0, compactions: 0,
                              exit: -1, memory: BenchMemory(), thermal: heat(), contended: false,
                              files: BenchFiles(folder: folders.folder.path, events: folders.events.path, errors: folders.errors.path,
                                                verify: folders.verifyLog.path),
                              steps: [], nonce: cell.nonce, started: Date())
        let execution: Execution
        // On battery at the start or the end: the Mac may have slowed down for it.
        let power = BenchMac.power()
        do {
            let prompt = BenchTask.prompt(try cell.task.instruction(), nonce: cell.nonce)
            // The packages that a task of the person's own brings along are no work of the run's.
            let own = cell.task.verify.exit == true ? try OwnTask.read(cell.task.folder) : nil
            try await BenchSandbox.prepare(folders, task: cell.task, root: root, git: git, ignoring: cell.harness.scratch + (own?.origin.taken ?? []))
            let limit = Duration.seconds(Double(cell.task.timeout) * max(cell.patience, 0.001))
            execution = cell.harness == .oracle ? try await oracle(task: cell.task, folders: folders, limit: limit)
                : try await execute(harness: cell.harness, model: cell.model, window: cell.window, folders: folders, prompt: prompt,
                                    turns: cell.task.maxTurns, budget: cell.task.maxTurns, limit: limit, tests: cell.task.testCommands ?? [],
                                    rules: cell.task.verify.exit == true ? BenchSandbox.swift(cell.task.repository) : [], stop: stop, live: live)
        } catch {
            record.error = error.localizedDescription
            return record
        }
        let trace = execution.trace, ending = execution.ending
        record.wall = execution.wall
        record.exit = ending.status
        record.memory = execution.memory
        record.server = execution.server
        record.thermal = execution.thermal
        let ended = BenchMac.power()
        if power != nil || ended != nil { record.power = power == "battery" || ended == "battery" ? "battery" : "ac" }
        record.sampling = BenchSampling.distinct(execution.requests)
        record.effort = BenchSampling.effort(record.sampling)
        if ending.stopped {
            record.error = "Stopped."
            return record
        }
        var values = environment
        values["TMPDIR"] = folders.temporary.path + "/"
        let verdict = await BenchVerifier.verify(cell.task, cell: folders, shell: shell, environment: values, hidden: hidden)
        record.verdict = verdict
        // What worked before and was broken: the hidden `keep` group's tests that failed. A run that broke the build
        // has every test failed, `verdict.tests == 0`.
        // Tampered tests count none, and tests that ran out of time never got to the rest: neither says what broke.
        if (cell.task.verify.groups ?? []).contains("keep"), verdict.tampered == nil, !verdict.timedOut, let keep = verdict.group("keep") {
            record.regression = keep.total - keep.tests
        }
        let review = await BenchSandbox.review(folders, git: git)
        if let review {
            record.diff = review.diff
            record.elided = review.elided
            if let expected = cell.task.expectedFiles { record.scope = BenchScope(changed: review.paths, expected: expected) }
        }
        // A harness that says only which tools it used, as it ends, says nothing of what it ran or how often.
        record.loops = trace.summary ? nil : trace.loops
        record.reported = trace.reported
        record.firstReply = trace.firstReply
        // What the harness does not say of its prompts, the replies through the proxy do.
        let prompts = execution.requests.filter { BenchProxy.generating.contains($0.path) }.compactMap(\.prompt)
        record.firstPrompt = trace.firstPrompt ?? prompts.first
        record.largestPrompt = trace.largestPrompt ?? prompts.max()
        record.tools = trace.tools
        record.retries = trace.retries
        record.compactions = trace.compactions
        record.turns = trace.turns
        record.stop = trace.stop
        record.cut = BenchRunner.cut(execution.requests)
        record.steps = trace.steps
        // Out of turns: the proxy refused a request past the task's limit, or the harness stopped at its own.
        let turnsOut = ending.spent || trace.stop == "error_max_turns" || execution.requests.contains { $0.overTurns == true }
        record.limit = ending.timedOut ? "time" : (turnsOut ? "turns" : nil)
        let (outcome, problem) = BenchRunner.outcome(trace: trace, ending: ending, verdict: verdict, errors: execution.errors,
                                                     requests: engine.proxy == nil ? nil : execution.requests,
                                                     turns: turnsOut ? cell.task.maxTurns : nil, launcher: execution.launcher,
                                                     harness: cell.harness.id)
        record.outcome = outcome
        record.error = problem
        if let tests = cell.task.testCommands, !tests.isEmpty, !trace.summary {
            // It ended of itself when it was neither stopped nor out of time or turns.
            record.testUse = trace.testUse(finished: !ending.timedOut && record.limit == nil, aimsRed: cell.task.kind == .tests)
        }
        if engine.proxy != nil {
            // The proxy forwards the run's requests alone: the engine's own count says whether another client's came.
            if let served = execution.served, let server = record.server {
                record.contended = BenchRunner.contended(served: served, made: server.requests)
            }
        } else if let server = record.server {
            // A harness that does not count its requests, as Codex and Goose, made one for each of its turns, and one
            // for each tool call and one more at most: at most, so that only another client's requests can pass it.
            let made = trace.reported.calls ?? trace.turns ?? (trace.tools.calls + 1)
            record.contended = BenchRunner.contended(served: server.requests, made: made)
        }
        if let notes, outcome.counts {
            let log = outcome == .passed ? nil : try? String(contentsOf: folders.verifyLog, encoding: .utf8)
            notes(BenchNotes(change: review?.patch, output: log.map { BenchNotes.output($0, verdict: verdict) }, words: trace.words, thinking: trace.thinking), record)
        }
        await BenchSandbox.tidy(folders, passed: outcome == .passed, keeping: keeping)
        return record
    }

    /// A harness's first run, untimed for the table: "Reply with OK." in an empty folder. It loads the model and fills
    /// the engine's cache with the harness's own prompt, the steady state a person works in. Its time and its first
    /// prompt are the harness's cold start.
    @concurrent func warmUp(_ harness: BenchHarness, model: String, window: Int?, run: String, patience: Double = 1,
                            stop: @escaping @Sendable () -> Bool = { false }) async -> BenchColdStart {
        let folders = BenchSandbox.Cell(run: run, task: "warm-up", harness: harness.id, repeat: 1, root: root)
        var cold = BenchColdStart(harness: harness.id)
        do {
            guard BenchSandbox.inside(folders.folder, root: root) else { throw BenchSandbox.Fault.outside(folders.folder.path) }
            BenchSandbox.remove(folders.folder)
            for folder in [folders.work, folders.temporary] {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            // A repository, as a task's copy is: OpenCode looks for `.opencode` folders from where it starts up to the
            // repository's top, and outside a repository up to `/`. In a bare folder it finds the person's
            // `~/.opencode`, which its installer makes, and stops on the .gitignore it may not write there.
            if let git { try await BenchSandbox.repository(folders, git: git) }
            let execution = try await execute(harness: harness, model: model, window: window, folders: folders,
                                              prompt: BenchColdStart.prompt, turns: 3,
                                              limit: .seconds(BenchColdStart.timeout * max(patience, 0.001)), stop: stop, live: { _ in })
            let trace = execution.trace
            cold.seconds = execution.wall
            cold.promptTokens = trace.firstPrompt ?? execution.server.flatMap { $0.requests == 1 ? $0.prompt : nil }
            cold.requests = execution.server?.requests
            cold.prefill = execution.server?.prefill
            cold.ok = trace.finished && !trace.failed && !execution.ending.timedOut && !execution.ending.stopped
            if !cold.ok {
                let fake = BenchVerdict()
                let judged = BenchRunner.outcome(trace: trace, ending: execution.ending, verdict: fake, errors: execution.errors,
                                                 requests: engine.proxy == nil ? nil : execution.requests,
                                                 launcher: execution.launcher, harness: harness.id)
                cold.error = execution.ending.stopped ? "Stopped." : execution.ending.timedOut ? BenchColdStart.late : judged.1 ?? "Ended without a result."
                cold.setup = judged.0 == .infra
                // No whole reply of the model reached the harness: its tasks would end the same way. One that had its
                // reply and then stopped for something else, as at its limit of turns, works with the model.
                let answered = engine.proxy == nil ? (trace.reported.calls ?? 0) > 0 || (trace.turns ?? 0) > 0
                    : execution.requests.contains { BenchProxy.generating.contains($0.path) && $0.status == 200 && !$0.aborted && ($0.completion ?? 0) > 0 }
                if !cold.setup, !execution.ending.stopped, !answered { cold.leftOut = true }
            }
        } catch {
            cold.error = error.localizedDescription
            cold.setup = true
        }
        try? fm.removeItem(at: folders.work)
        try? fm.removeItem(at: folders.repository)
        return cold
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// A problem in a sentence.
    struct Problem: LocalizedError {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    /// The outcome, and what went wrong in a line. Work that passes the hidden tests is solved, whatever was printed on
    /// the way. Else the infrastructure's failures come first: they are not the harness's.
    /// `requests` are the proxy's records of the run, nil where it reached the engine directly; they say whether the
    /// engine answered, and whether the harness asked it anything. `turns` is the run's limit of turns, where it ran
    /// out of them. `launcher` is the engine's program that starts the harness, as oMLX's `omlx-cli`, and `harness` the
    /// harness's own name.
    ///
    /// A harness starts through the account's shell, whose own files may print anything first, such as "command not
    /// found" of a program that is no longer installed. So what was printed only says why a run did not start where
    /// nothing else says that it did, and only a line that names the program itself.
    static func outcome(trace: BenchTrace, ending: BenchProcess.Ending, verdict: BenchVerdict, errors: String,
                        requests: [BenchProxy.Record]? = nil, turns: Int? = nil, launcher: String? = nil,
                        harness: String? = nil) -> (BenchOutcome, String?) {
        if verdict.passed { return (.passed, nil) }
        // The hidden tests ran out of time for the reference solution too: the Mac's failure, not the harness's.
        if verdict.unchecked == true { return (.infra, verdict.problem) }
        let said = trace.error
        let words = (trace.notes + errors.split(whereSeparator: \.isNewline).map(String.init)).filter { !$0.isEmpty }
        let complaint = words.joined(separator: "\n").lowercased()
        let last = words.last { !$0.hasPrefix("Launching ") }.map { BenchParser.line($0, 200) }
        // Whether the harness was there: behind the proxy, it asked the model something; without it, its stream has events.
        let ran = requests.map { $0.contains { BenchProxy.generating.contains($0.path) } } ?? (trace.events > 0)
        /// The line that says the shell could not start a program, where nothing says that it ran.
        func absent(_ program: String?) -> String? {
            guard let program, ending.status == 127 || !ran else { return nil }
            return words.last { missing(program, in: [$0]) }.map { BenchParser.line($0, 200) }
        }
        // The launcher is not there; or the harness, its own failure, which counts.
        if let line = absent(launcher) { return (.infra, line) }
        if let line = absent(harness) { return (.unstarted, line) }
        // oMLX's launcher says so when the server is not there, before any harness starts.
        let offline = trace.events == 0 && (complaint.contains("server is not running")
                                            || requests == nil && complaint.contains("connection refused"))
        if offline { return (.infra, last ?? "The harness did not start.") }
        // The engine as the proxy saw it: not there, without the model, or never answering a request for a reply.
        if let requests, let fault = BenchProxy.engineFault(requests) { return (.infra, fault) }
        // The app's own sandbox did not start. Once the harness runs, the words are of a sandbox it tried to make itself.
        if !ran && complaint.contains("sandbox-exec:") { return (.infra, last ?? "The harness did not start.") }
        if ending.status == 127 { return (.unstarted, last ?? "The harness did not start.") }
        // Nothing reached the model, which says nothing of the harness when the engine was not there or had no such
        // model. Behind the proxy, its records say so, above; where it has none at all, the proxy itself was not there.
        if let said, (trace.reported.calls ?? 0) == 0, requests?.isEmpty ?? true {
            let lost = ["connection_failed", "econnrefused", "unable to connect", "connection refused", "fetch failed"]
            // 502 is the benchmark's proxy finding no engine behind it.
            let status = requests == nil && [404, 401, 403, 502].contains(trace.errorStatus ?? 0)
            if status || lost.contains(where: said.lowercased().contains) || (requests == nil && said.lowercased().contains("not found")) {
                return (.infra, "The engine did not answer: " + said)
            }
        }
        if trace.memory { return (.memory, said) }
        if ending.timedOut { return (.timeout, "Ran out of time.") }
        if let turns { return (.failed, "Ran out of turns: the task allows \(turns) requests to the model.") }
        // A reply that ran into the limit its harness had asked for ends the run, however the harness then puts it.
        let cut = BenchRunner.cut(requests ?? [])
        if cut != nil || trace.cutOff { return (.failed, BenchStats.cutOff(cut) + ".") }
        // The engine broke off the last reply, most often as it couldn't read a tool call the model wrote. The harness ended
        // on that, and did not crash.
        if trace.failed, requests?.last(where: { BenchProxy.generating.contains($0.path) })?.broken == true {
            return (.failed, BenchStats.brokenOff + (said ?? "it gave no reason."))
        }
        if trace.failed || !trace.finished || ending.status != 0 {
            // What the harness said last, where its trace says nothing: most often why it stopped.
            let status = trace.finished ? "Exited with status \(ending.status)." : "Ended without a result."
            let why = said ?? last.map { status + " It said: " + $0 } ?? status
            return (ran ? .crashed : .unstarted, ran ? why : "It ended before it asked the model anything. " + why)
        }
        return (.failed, verdict.problem)
    }

    /// The program that starts a harness, when it is not the harness itself: oMLX's launcher or the app's helper, which
    /// not there is a setup problem. Codex and Copilot CLI on oMLX start by their own name, with the app's recipe: not
    /// there, the harness did not start, and that is its own.
    static func launcher(_ launch: [String], of harness: String) -> String? {
        launch.first == harness ? nil : launch.first
    }

    /// Whether a shell said it could not find or run a program, by its path or its name, as zsh and bash say it, or
    /// the sandbox it was to start in.
    static func missing(_ program: String, in lines: [String]) -> Bool {
        let path = program.lowercased(), name = (path as NSString).lastPathComponent
        return lines.contains { line in
            let line = line.lowercased().trimmingCharacters(in: .whitespaces)
            return [name, path].contains { word in
                line.hasSuffix("command not found: " + word) || line.hasSuffix("no such file or directory: " + word)
                    || line.hasSuffix(": " + word + ": command not found") || line.hasSuffix(": " + word + ": no such file or directory")
                    || line.hasPrefix("sandbox-exec: execvp() of '" + word + "' failed")
            }
        }
    }

    /// The tokens after which the run's last reply was cut off by the limit its request asked for, as the proxy counted them.
    /// Only a request that offers tools is the agent's own: a title or a summary beside it has a small limit and meets it.
    static func cut(_ requests: [BenchProxy.Record]) -> Int? {
        let last = requests.last { BenchProxy.generating.contains($0.path) && (200 ..< 300).contains($0.status) && ($0.sampling?.tools ?? 0) > 0 }
        guard let last, let written = last.completion, let most = last.sampling?.maxTokens, most > 0, written >= most else { return nil }
        return written
    }

    /// Whether the engine served clearly more requests than the harness made: another client used it meanwhile.
    /// Harnesses make a few of their own that their streams leave out, such as OpenCode's title.
    static func contended(served: Int, made: Int) -> Bool { served > made + max(3, made / 2) }

    static func thermal(_ state: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

/// Scores a run's work with the task's hidden tests, in a copy of its own, after the harness has gone.
enum BenchVerifier {
    /// The run's verdict, with the seconds it took to reach. Hidden tests that run out of time say nothing yet: on a busy
    /// Mac a right solution's do too. So the reference solution goes through them then, and the run's work once more after
    /// it, with a limit that goes by what the reference took. Out of time again, the work never finishes, and failed. Where
    /// the reference does not get through them either, the work could not be checked (`unchecked`), and is not counted.
    @concurrent static func verify(_ task: BenchTask, cell: BenchSandbox.Cell, shell: ChatShell = .account,
                                   environment: [String: String] = env, sandboxed: Bool = true, hidden: [URL] = []) async -> BenchVerdict {
        if task.verify.exit == true {
            var verdict = BenchVerdict()
            guard let own = try? OwnTask.read(task.folder) else {
                verdict.problem = "The task can't be read."
                return verdict
            }
            let clean = environment.filter { key, _ in !ChatEnvironment.foreign.contains(key) && !ChatEnvironment.foreignPrefixes.contains(where: key.hasPrefix) }
            return await OwnVerifier.verify(own, cell: cell, shell: shell, environment: clean, hidden: hidden).verdict
        }
        let clock = BenchClock.awake, began = clock.now()
        var verdict = await score(task, cell: cell, shell: shell, environment: environment, sandboxed: sandboxed, limit: task.verify.timeout)
        if verdict.timedOut, verdict.tampered == nil {
            let first = task.verify.timeout, most = first * 2
            let reference = await Self.reference(task, beside: cell, shell: shell, environment: environment, sandboxed: sandboxed, limit: most)
            if reference.verdict.passed {
                // A task's limit is at least three times what its reference takes (Tests/suite.sh): so it is now.
                let limit = max(first, Int((reference.seconds * 3).rounded(.up)))
                verdict = await score(task, cell: cell, shell: shell, environment: environment, sandboxed: sandboxed, limit: limit)
                verdict.reference = reference.seconds
                if verdict.timedOut, verdict.tampered == nil {
                    verdict.problem = "The hidden tests ran out of time twice, the second time after \(BenchFormat.duration(Double(limit))), where the "
                        + "reference solution's took \(BenchFormat.duration(max(reference.seconds, 1))): its change never finishes."
                }
            } else {
                verdict.unchecked = true
                verdict.problem = "The work could not be checked. Its hidden tests ran out of time, and the reference solution "
                    + (reference.verdict.timedOut ? "did not get through them in \(BenchFormat.duration(Double(most))) either: this Mac was too busy."
                        : "does not pass them on this Mac now either.")
            }
        }
        verdict.seconds = clock.seconds(since: began)
        return verdict
    }

    /// The reference solution's verdict on this Mac now, and the seconds it took: laid over the task as given in a cell of
    /// its own beside the run's work, which the run can't reach and which goes again at once.
    private static func reference(_ task: BenchTask, beside cell: BenchSandbox.Cell, shell: ChatShell, environment: [String: String],
                                  sandboxed: Bool, limit: Int) async -> (verdict: BenchVerdict, seconds: Double) {
        let place = BenchSandbox.Cell(folder: cell.folder.appendingPathComponent("reference"))
        BenchSandbox.remove(place.folder)
        defer { BenchSandbox.remove(place.folder) }
        do {
            try fm.createDirectory(at: place.temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.copyItem(at: task.repository, to: place.work)
            _ = try BenchSandbox.overlay(task.solution, on: place.work, root: cell.folder)
        } catch { return (BenchVerdict(), 0) }
        let clock = BenchClock.awake, began = clock.now()
        let verdict = await score(task, cell: place, shell: shell, environment: environment, sandboxed: sandboxed, limit: limit)
        return (verdict, clock.seconds(since: began))
    }

    /// Copies the work, puts back the files the task protects, lays the hidden tests over it as `hidden_tests/`, and
    /// runs the task's test command, at most `limit` seconds, in a stricter sandbox: no network, writes only to the copy.
    private static func score(_ task: BenchTask, cell: BenchSandbox.Cell, shell: ChatShell, environment: [String: String],
                              sandboxed: Bool, limit: Int) async -> BenchVerdict {
        var verdict = BenchVerdict()
        guard BenchSandbox.settle(cell) else {
            verdict.problem = "The run left no copy of the task to check."
            return verdict
        }
        do {
            try? fm.removeItem(at: cell.verify)
            try fm.copyItem(at: cell.work, to: cell.verify)
            try? fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
            for path in task.protected {
                let original = task.repository.appendingPathComponent(path)
                if !same(original, cell.work.appendingPathComponent(path)) { verdict.editedTests = true }
                // The copy is the harness's work: a link that it left in a folder's place is taken away, never followed.
                try ProjectNeeds.clear(path, in: cell.verify.path)
                if fm.fileExists(atPath: original.path) { try ProjectNeeds.clone(original.path, to: cell.verify.appendingPathComponent(path).path) }
            }
            let tests = cell.verify.appendingPathComponent("hidden_tests")
            try? fm.removeItem(at: tests)
            try fm.copyItem(at: task.hidden, to: tests)
        } catch {
            verdict.problem = "Can't prepare the tests: \(error.localizedDescription)"
            return verdict
        }
        var command = task.verify.command
        if sandboxed {
            guard let profile = try? BenchSandbox.verifyProfile(cell: cell) else {
                verdict.problem = "Can't fence in the tests."
                return verdict
            }
            command = [BenchSandbox.sandbox, "-p", profile] + command
        }
        var values = environment
        values["TMPDIR"] = cell.temporary.path + "/"
        // The toolchains' caches start empty, where the profile lets the tests write: nothing a run left in its
        // own is what the tests build or run.
        let home = BenchSandbox.verifierHome(cell)
        BenchSandbox.remove(home)
        try? fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        values.merge(BenchSandbox.toolchains(home: home)) { $1 }
        // A task whose runner says its verdict on the channel is scored from the channel alone: what the code under
        // test prints, or leaves behind to print later, reaches standard output and never the verdict.
        let channel = task.verify.channel == true, inner = max(1, limit * 9 / 10)
        if channel {
            values["SHELLSTAR_VERDICT_FD"] = String(BenchProcess.channelDescriptor)
            // The runner's own limit, inside the verifier's: a test that hangs is cut off, and the rest still count.
            values["SHELLSTAR_TEST_SECONDS"] = String(inner)
        }
        let clock = BenchClock.awake, began = clock.now()
        guard let result = await BenchProcess.run([shell.path] + shell.arguments(command), environment: values,
                                                  directory: cell.verify.path, patience: .seconds(limit),
                                                  channel: channel) else {
            verdict.problem = "Can't run the tests."
            return verdict
        }
        try? (result.output + (result.errors.isEmpty ? "" : "\n--- stderr ---\n" + result.errors)
              + (result.channel.map { "\n--- verdict ---\n" + $0 } ?? ""))
            .write(to: cell.verifyLog, atomically: true, encoding: .utf8)
        let took = clock.seconds(since: began)
        let said = channel ? result.channel ?? "" : result.output
        if let (passed, total) = BenchVerdict.score(said) {
            verdict.tests = passed
            verdict.total = total
        }
        let groups = BenchVerdict.groups(said)
        verdict.groups = groups.isEmpty ? nil : groups
        if channel {
            let results = BenchVerdict.results(said)
            verdict.results = results.isEmpty ? nil : results
            verdict.resolution = BenchVerdict.resolution(said)
            verdict.tampered = BenchVerdict.tampered(said)
        }
        verdict.passed = result.ending.status == 0 && !result.ending.timedOut
            && BenchVerdict.complete(tests: verdict.tests, total: verdict.total, groups: groups, named: task.verify.groups ?? [])
            && (!channel || verdict.resolution == .full && verdict.tampered == nil)
        // A runner with the channel ends the tests itself, a little before the limit, and says those left as missing.
        verdict.timedOut = result.ending.timedOut || (channel && !verdict.passed && took >= Double(inner))
        if !verdict.passed {
            let unsaid = (task.verify.groups ?? []).filter { verdict.group($0) == nil }
            // "5 of 18 tests passed: target 0/8, keep 5/10."
            let each = groups.isEmpty ? "." : ": " + groups.map { "\($0.name) \($0.tests)/\($0.total)" }.joined(separator: ", ") + "."
            let count: String = "\(verdict.tests ?? 0) of \(verdict.total ?? 0) tests passed" + each
            let problem: String = verdict.timedOut ? "The tests ran out of time."
                : verdict.total == nil ? "The tests said no score."
                : !unsaid.isEmpty ? "The tests said no score for " + unsaid.joined(separator: " and ") + "."
                : channel && verdict.resolution == nil ? "The tests said no resolution."
                : count
            verdict.problem = verdict.tampered.map { why in "The tests were tampered with: " + BenchVerdict.short(why) + "." } ?? problem
        }
        return verdict
    }

    /// Whether two files or folders hold the same, file by file.
    static func same(_ a: URL, _ b: URL) -> Bool {
        var folderA: ObjCBool = false, folderB: ObjCBool = false
        let hasA = fm.fileExists(atPath: a.path, isDirectory: &folderA), hasB = fm.fileExists(atPath: b.path, isDirectory: &folderB)
        guard hasA == hasB else { return false }
        guard hasA else { return true }
        guard folderA.boolValue == folderB.boolValue else { return false }
        if !folderA.boolValue { return fm.contentsEqual(atPath: a.path, andPath: b.path) }
        let names = Set((try? fm.contentsOfDirectory(atPath: a.path)) ?? []).union((try? fm.contentsOfDirectory(atPath: b.path)) ?? [])
            .filter { $0 != "__pycache__" && $0 != ".DS_Store" }
        return names.allSatisfy { same(a.appendingPathComponent($0), b.appendingPathComponent($0)) }
    }
}
