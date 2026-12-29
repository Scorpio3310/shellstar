import AppKit
import Foundation
import Synchronization

// MARK: What a check finds

/// How one check came out: fine, something to look at, a newer version, or not checked because what it needs is missing.
enum CheckVerdict: Sendable {
    case passed, attention, update, unchecked
}

/// What a row offers. Only what is safe and within the app's own settings: load the model, update a harness, set the
/// project's launch options, open or show a file. Nothing of a harness's own settings is ever changed.
enum CheckAction: Hashable, Sendable {
    case load(String)
    case loadAndTest(String)
    /// Sends the tool-call test for a model the engine says nothing of loading.
    case test
    /// A harness's own update, by its id, as Update… in a project runs it.
    case update(String)
    /// Lets a harness's new chats begin in the Chat view again, after it could not be followed there.
    case tryChat(String)
    /// Starts the project's Codex chats with this context window, in its launch options.
    case window(Int)
    case launchOptions
    case reveal(String)
    case open(String)

    var title: String {
        switch self {
        case .load: "Load"
        case .loadAndTest: "Load and Test"
        case .test: "Test"
        case .update: "Update…"
        case .tryChat: HarnessUnread.tryAgain
        case .window(let size): "Use \(Catalog.size(size))"
        case .launchOptions: "Open Launch Options"
        case .reveal: "Show in Finder"
        case .open: "Open"
        }
    }
}

struct CheckRow: Identifiable, Equatable, Sendable {
    let id: String
    var verdict: CheckVerdict
    var title: String
    var detail: String
    /// What the row says on its right: a version, a size, the memory it takes.
    var value = ""
    /// The longer explanation that Explain opens beneath the row. Empty when there is none.
    var explanation = ""
    /// Buttons on the row.
    var actions: [CheckAction] = []
    /// Buttons in the explanation, the last of them the default.
    var fixes: [CheckAction] = []
    /// Still under way.
    var busy = false
}

struct CheckSection: Identifiable, Equatable, Sendable {
    let title: String
    var rows: [CheckRow]
    var id: String { title }
}

/// What is checked: one project with its engine, harness, model and launch options, or new projects when there is none.
struct CheckSubject: Hashable, Sendable {
    /// Empty for new projects.
    var path: String
    var name: String
    var tool: String
    var kind: EngineKind
    var model: String
    var options: String
    /// The engine of the chat it is checked for, by its identity, where that is another one than the project's. Else empty.
    var chat = ""
    var project: Bool { !path.isEmpty }
}

/// What a chat runs on, where its project is set to another engine: Check Setup asked for from that chat checks this.
struct CheckedChat: Sendable {
    var engine: any Engine
    var model: String
}

struct CheckReport: Equatable, Sendable {
    var subject: CheckSubject
    var engine: String
    var sections: [CheckSection]
    var at: Date
    var rows: [CheckRow] { sections.flatMap(\.rows) }
    func count(_ verdict: CheckVerdict) -> Int { rows.count { !$0.busy && $0.verdict == verdict } }
    var busy: Bool { rows.contains(where: \.busy) }

    /// "2 things to look at", or "Everything checks out".
    var headline: String {
        let issues = count(.attention)
        if busy && issues == 0 { return "Checking…" }
        return issues == 0 ? "Everything checks out" : issues == 1 ? "1 thing to look at" : "\(issues) things to look at"
    }
    /// "7 checks passed · 1 update · checked for design-system with Codex on oMLX".
    var tally: String {
        func counted(_ n: Int, _ one: String, _ many: String) -> String { "\(n) " + (n == 1 ? one : many) }
        var parts = [counted(count(.passed), "check passed", "checks passed")]
        if count(.update) > 0 { parts.append(counted(count(.update), "update", "updates")) }
        if count(.unchecked) > 0 { parts.append("\(count(.unchecked)) not checked") }
        parts.append("checked for \(subject.name) with \(Harness.named(subject.tool).name) on \(engine)")
        return parts.joined(separator: " · ")
    }
}

// MARK: The checks

/// Each check's verdict from what was found. Nothing here asks anyone: the model hands in the answers, and the checks
/// hand in their own.
enum Checks {
    /// "3 ms", "1.2 s".
    static func time(_ elapsed: Duration) -> String {
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        if ms < 1 { return "under 1 ms" }
        if ms < 1000 { return "\(Int(ms.rounded())) ms" }
        return String(format: "%.1f s", ms / 1000)
    }
    /// Where the engine is, for the row's line and for when it does not answer.
    static func place(local: Bool, port: Int?, host: String?) -> (said: String, at: String) {
        if !local, let host { return ("At \(host)", "at \(host)") }
        if let port { return ("On this Mac, port \(port)", "on port \(port) of this Mac") }
        return ("On this Mac", "on this Mac")
    }

    // MARK: Engine

    static func engine(_ state: Catalog.State, name: String, place: (said: String, at: String), elapsed: Duration, version: String?, keyless: String? = nil) -> CheckRow {
        var row = CheckRow(id: "engine", verdict: .attention, title: "", detail: "", value: version ?? "")
        let message = Catalog(state: state, engine: name).message
        switch state {
        case .ready, .empty:
            row.verdict = .passed
            row.title = "\(name) answers"
            row.detail = "\(place.said), in \(time(elapsed))."
        case .loading:
            row.verdict = .passed
            row.title = "\(name) answers"
            row.detail = "\(place.said), in \(time(elapsed)). It is loading a model."
        case .offline:
            row.title = "\(name) does not answer"
            row.detail = "Nothing answers \(place.at). Start \(name), then check again."
        case .timeout:
            row.title = "\(name) is not responding"
            row.detail = "It did not answer in 10 seconds. It may be busy loading a model."
        case .auth:
            // Without a key nothing was refused.
            row.title = keyless == nil ? "\(name) refused the key" : "\(name) wants a key"
            row.detail = (keyless ?? message) + "."
        case .invalid, .localOnly:
            row.title = "\(name) can't be used"
            row.detail = message + "."
        case .checking:
            row.verdict = .unchecked
            row.title = "Checking \(name)"
            row.detail = ""
        }
        return row
    }

    /// The project's model: whether the engine has it, and whether it is in memory.
    static func model(_ id: String, in catalog: Catalog, harness: String, engine: String, loads: Bool) -> CheckRow {
        let row = CheckRow(id: "model", verdict: .attention, title: "", detail: "")
        guard !id.isEmpty else {
            return CheckRow(id: row.id, verdict: .attention, title: "No model is chosen", detail: "Choose one on the project's page.")
        }
        guard let model = catalog.model(id) else {
            return CheckRow(id: row.id, verdict: .attention, title: "\(id) is not on \(engine)",
                            detail: "\(engine) has no model of that name. Choose another on the project's page.")
        }
        let memory = catalog.memory(model)
        if model.blocked {
            return CheckRow(id: row.id, verdict: .attention, title: "\(model.id) can't be used with \(harness)", detail: model.reason + ".", value: memory)
        }
        if let remote = model.remote {
            return CheckRow(id: row.id, verdict: .passed, title: "\(model.id) runs at \(remote)",
                            detail: "\(engine) sends every prompt of a chat there. Nothing of it runs on this Mac.")
        }
        if model.loading {
            return CheckRow(id: row.id, verdict: .unchecked, title: "\(model.id) is loading", detail: "This project's model for \(harness).", value: memory)
        }
        if model.loaded {
            return CheckRow(id: row.id, verdict: .passed, title: "\(model.id) is loaded", detail: "This project's model for \(harness).", value: memory)
        }
        if model.served || !loads {
            return CheckRow(id: row.id, verdict: .passed, title: "\(model.id) is available",
                            detail: "\(engine) answers with it whenever it is asked.", value: memory)
        }
        return CheckRow(id: row.id, verdict: .passed, title: "\(model.id) is not loaded",
                        detail: "The first chat loads it, and waits until it is in memory.", value: memory, actions: [.load(model.id)])
    }

    // MARK: Model

    /// The tool-call test. `result` is nil when it was not sent.
    static func toolCalls(_ result: ToolProbe.Result?, model: Model?, engine: String, harness: String, route: ToolProbe.Route,
                          loads: Bool, busy: Bool = false) -> CheckRow {
        var row = CheckRow(id: "tools", verdict: .unchecked, title: "Tool calls were not tested", detail: "")
        let sent = "The test sent one request to \(route.rawValue), as \(harness) sends its own, with a single test tool and a fixed "
            + "prompt that asks the model to call it. Nothing of yours was in it."
        if busy {
            row.title = "Testing tool calls…"
            row.detail = "The model was sent one short request with a test tool."
            row.busy = true
            return row
        }
        guard let result else {
            guard let model else { row.detail = "There is no model to test."; return row }
            if model.loading { row.detail = "The model is still loading. Check again once it is in memory." }
            else if model.served || model.cloud || !loads {
                row.detail = model.remote.map { "The test's one request would go to \($0), so it runs only when you ask." }
                    ?? "\(engine) may load the model for the test, so it runs only when you ask."
                row.actions = [.test]
            } else {
                row.detail = "The test needs the model in memory, and Check Setup loads none unasked."
                row.actions = [.loadAndTest(model.id)]
            }
            return row
        }
        row.verdict = .attention
        switch result {
        case .called:
            row.verdict = .passed
            row.title = "Tool calls work"
            row.detail = "The model called a test tool and \(engine) read the call: harnesses can run commands and edit files."
        case .text:
            row.title = "\(engine) did not read the model's tool call"
            row.detail = "The model wrote its call as text, so \(harness) would see no call and do nothing."
            row.explanation = "Asked to call a test tool, the model wrote the call into its reply as plain text, and \(engine) did not "
                + "turn it into a tool call. A harness acts only on the calls the engine reads, so its commands and edits would not run. "
                + "How a model's calls are read depends on its chat template and on \(engine)'s parser for it: another version or "
                + "quantization of the model may read correctly. " + sent
        case .malformed(let why):
            row.title = "The model's tool call is malformed"
            row.detail = "\(engine) read a call, but \(why)."
            row.explanation = "A harness can't run a call it can't read, and the turn stops or goes in circles. " + sent
        case .noCall:
            row.title = "The model did not call the test tool"
            row.detail = "It answered in words when it was asked to call a tool, as a harness asks all the time."
            row.explanation = "Harnesses run commands and edit files through tool calls. A model that answers in words instead does "
                + "nothing in a chat. " + sent
        case .truncated:
            row.verdict = .unchecked
            row.title = "Tool calls were not proven"
            row.detail = "The model wrote \(ToolProbe.limit.formatted(.number.locale(Locale(identifier: "en_US")))) tokens, all the test "
                + "allows, without a call. A model that thinks first may need more."
        case .refused(let code, let words):
            row.title = "\(engine) refused the test"
            row.detail = code == 404
                ? "It does not answer at \(route.rawValue), which \(harness) uses."
                : "HTTP \(code)" + (words.isEmpty ? "." : ": " + words + (words.hasSuffix(".") ? "" : "."))
            row.explanation = sent
        case .timeout:
            row.title = "The test got no answer in \(Int(ToolProbe.patience)) seconds"
            row.detail = "The model may be busy with other requests, or too slow for \(harness)."
            row.explanation = sent
        case .unreachable:
            row.verdict = .unchecked
            row.detail = "\(engine) could not be reached for the test."
        }
        return row
    }

    /// What a harness is told the model holds, set against what the engine gives it. Both are known, or there is no row.
    struct Window: Equatable, Sendable {
        enum Source: Equatable, Sendable {
            /// The engine's own figure, as its launcher or the app's recipe tells the harness.
            case engine
            /// The project's launch options for Codex.
            case options
            /// Claude Code on oMLX gets the smallest window of the model and its tier models. `options`: the tier is set in
            /// the project's launch options.
            case tier(role: String, model: String, options: Bool)
        }
        var told: Int
        var given: Int
        var source: Source
    }

    /// The window a project's harness is told, and the one its engine gives the model. Nil wherever either is not known:
    /// Ollama's own launcher for Claude Code, a window that is only an estimate until the model is loaded, a harness that
    /// the app does not tell, and a setting in the harness's own files whose value is not read.
    static func window(tool: String, engine: any Engine, catalog: Catalog, model id: String, options: String,
                       claude: [ClaudeOverride], files: [HarnessFile]) -> Window? {
        guard let model = catalog.model(id), !model.blocked else { return nil }
        let kind = engine.kind
        if kind == .ollama && tool == "claude" && (engine as? OllamaEngine)?.proxied != true { return nil }
        let integrated = kind == .omlx && Harness.named(tool).integrated
        if !integrated {
            // The app's recipes tell these harnesses the model's window. Qwen Code gets it only through a settings file
            // that the recipe may not be able to read, so it is left out.
            guard ["claude", "codex", "opencode", "pi", "omp", "vibe", "goose", "copilot"].contains(tool),
                  EngineRun.refusal(tool, on: engine) == nil else { return nil }
        }
        // Until it is loaded, another engine's window is its own guess.
        if kind != .omlx && model.estimated && !model.loaded { return nil }
        // The model's own window: Claude Code's figure is lowered to its tier models', which is the harness's side.
        let raw = tool == "claude" ? catalog.adapted(to: "codex") : catalog
        guard let given = raw.model(model.id)?.limit, given > 0 else { return nil }
        if tool == "claude", !claude.filter({ !Set($0.keys).isDisjoint(with: ClaudeSettings.windows) }).isEmpty { return nil }
        var result = Window(told: given, given: given, source: .engine)
        if integrated && tool == "claude" {
            // As oMLX's launcher works it out: a tier named in the launch options over the one in oMLX's settings.
            let words = (try? LaunchOptions.read(options, for: "claude").launcher) ?? []
            var tiers: [(role: String, id: String, options: Bool)] = []
            for (role, id) in catalog.source?.roles ?? [] { tiers.append((role, id, false)) }
            for role in ["Opus", "Sonnet", "Haiku"] {
                guard let at = words.firstIndex(of: "--" + role.lowercased()), at + 1 < words.count else { continue }
                tiers.removeAll { $0.role == role }
                tiers.append((role, words[at + 1], true))
            }
            for tier in tiers {
                guard let limit = raw.model(tier.id)?.limit, limit > 0, limit < result.told else { continue }
                result = Window(told: limit, given: given, source: .tier(role: tier.role, model: tier.id, options: tier.options))
            }
        }
        if tool == "codex" {
            switch codexWindow(options) {
            case .unknown: return nil
            case .set(let told): return Window(told: told, given: given, source: .options)
            case .absent: break
            }
            // Codex's own config.toml: oMLX's launch sets no window of its own over it, the app's recipe does. Its value is not read.
            let keys = files.filter { $0.harness == "codex" }.flatMap(\.keys)
            if keys.contains(where: { $0.hasPrefix("profiles.") && $0.hasSuffix(".model_context_window") }) { return nil }
            if integrated && keys.contains("model_context_window") { return nil }
        }
        return result
    }
    enum Override: Equatable { case absent, set(Int), unknown }
    /// `-c model_context_window=N` in a project's Codex options, the last one winning, as in Codex.
    static func codexWindow(_ options: String) -> Override {
        guard let words = try? LaunchOptions.read(options, for: "codex").harness else { return .absent }
        var found = Override.absent, index = 0
        while index < words.count {
            let word = words[index]
            index += 1
            var setting: String?
            if word == "-c" || word == "--config" {
                guard index < words.count else { break }
                setting = words[index]
                index += 1
            } else if word.hasPrefix("--config=") {
                setting = String(word.dropFirst(9))
            } else if word.hasPrefix("-c"), word.count > 2, !word.hasPrefix("--") {
                setting = String(word.dropFirst(2))
            }
            guard let setting, let cut = setting.firstIndex(of: "="),
                  setting[..<cut].trimmingCharacters(in: .whitespaces) == "model_context_window" else { continue }
            let value = setting[setting.index(after: cut)...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "")
            if let number = Int(value), number > 0 { found = .set(number) } else { found = .unknown }
        }
        return found
    }
    /// The options with Codex's window set to `size`, and any earlier setting of it taken out.
    static func codexOptions(_ options: String, window size: Int) -> String {
        let words = (try? LaunchOptions.words(options)) ?? []
        var kept: [String] = [], index = 0
        func window(_ setting: String) -> Bool {
            setting.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) == "model_context_window" } ?? false
        }
        while index < words.count {
            let word = words[index]
            if (word == "-c" || word == "--config"), index + 1 < words.count, window(words[index + 1]) { index += 2; continue }
            if word.hasPrefix("--config="), window(String(word.dropFirst(9))) { index += 1; continue }
            if word.hasPrefix("-c"), word.count > 2, !word.hasPrefix("--"), window(String(word.dropFirst(2))) { index += 1; continue }
            kept.append(word)
            index += 1
        }
        return (kept + ["-c", "model_context_window=\(size)"]).map(LaunchOptions.quoted).joined(separator: " ")
    }

    /// "half the window", "a quarter of the window", "63% of the window".
    static func share(_ part: Int, of whole: Int) -> String {
        switch Double(part) / Double(whole) {
        case 0.5: "half the window"
        case 0.25: "a quarter of the window"
        case 0.75: "three quarters of the window"
        case let ratio: "\(Int((ratio * 100).rounded()))% of the window"
        }
    }

    static func window(_ window: Window, harness: String, engine: String, loaded: Bool, project: Bool) -> CheckRow {
        let told = Catalog.size(window.told), given = Catalog.size(window.given)
        var row = CheckRow(id: "window", verdict: .passed, title: "\(harness) knows the model's window",
                           detail: "\(harness) is told \(told), the window \(engine) gives the model.", value: told)
        guard window.told != window.given else { return row }
        row.verdict = .attention
        row.value = ""
        let gives = loaded ? "loaded the model with" : "loads the model with"
        if window.told > window.given {
            row.title = "\(harness) expects a larger window than the model has"
            row.detail = "\(harness) is set to \(told); \(engine) \(gives) \(given). Long chats will fail instead of compacting."
            row.explanation = "\(harness) is told the model holds a \(told) window, so it keeps sending the whole chat until the request "
                + "is larger than the \(given) \(engine) \(loaded ? "loaded it with" : "loads it with"), and the turn fails instead of compacting."
        } else {
            row.title = "\(harness) uses less of the window than the model has"
            row.detail = "\(harness) is set to \(told); \(engine) gives the model \(given). It compacts at \(share(window.told, of: window.given))."
            row.explanation = "\(harness) is told the model holds \(told), so it compacts the chat, summing up what came before, once it "
                + "nears \(told), though the model has room for \(given)."
        }
        switch window.source {
        case .engine: break
        case .options:
            row.explanation += " The project's launch options set the window."
            if project {
                row.explanation += " \(appName) can start this project's \(harness) chats with \(given), in its launch options; "
                    + "\(harness)'s own config.toml is not changed."
                row.fixes = [.launchOptions, .window(window.given)]
            }
        case .tier(let role, let model, let options):
            row.explanation += " \(engine) tells \(harness) the smallest window of the model and its tier models, because \(harness) keeps "
                + "one window for every tier. The \(role) model, \(model), has \(told)."
            if options {
                row.explanation += " It is set by --\(role.lowercased()) in this project's launch options."
                if project { row.fixes = [.launchOptions] }
            } else {
                row.explanation += " Choose a \(role) model with a larger window in \(engine)'s settings."
            }
        }
        return row
    }

    /// The model's memory against the engine's limit and the Mac's. The cache a chat builds up is not counted: no engine
    /// says enough of the model for an honest estimate.
    static func memory(_ model: Model, catalog: Catalog, engine: String, used: UInt64?, total: UInt64) -> CheckRow? {
        guard let need = model.memory, total > 0 else { return nil }
        let mac = Int(clamping: total), free = used.map { Int(clamping: total > $0 ? total - $0 : 0) }
        var row = CheckRow(id: "memory", verdict: .passed, title: "Fits in memory", detail: "")
        let cache = " Its cache, which grows with a chat, is not counted."
        if model.loaded, need > mac {
            // Loaded all the same: macOS keeps it in memory only by swapping, and every reply waits for the disk.
            row.verdict = .attention
            row.title = "Larger than the Mac's memory"
            row.detail = "It takes \(Catalog.bytes(need)), and the Mac has \(Catalog.bytes(mac)). macOS swaps to keep it loaded, which makes every reply slow."
            return row
        }
        if model.loaded {
            row.detail = "It takes \(Catalog.share(need, of: mac))" + (free.map { ", and \(Catalog.bytes($0)) of the Mac's memory is free." } ?? ".") + cache
            return row
        }
        row.verdict = .attention
        if let ceiling = catalog.ceiling, need > ceiling {
            row.title = "Larger than \(engine)'s memory limit"
            row.detail = "The model needs \(Catalog.bytes(need)); \(engine) allows its models \(Catalog.bytes(ceiling))."
        } else if need > mac {
            row.title = "Larger than the Mac's memory"
            row.detail = "The model needs \(Catalog.bytes(need)); the Mac has \(Catalog.bytes(mac))."
        } else if let free, need > free {
            row.title = "Needs more memory than is free"
            row.detail = "The model needs \(Catalog.bytes(need)), and \(Catalog.bytes(free)) of the Mac's \(Catalog.bytes(mac)) is free now. "
                + "macOS would have to compress or swap other programs' memory to load it."
        } else {
            row.verdict = .passed
            row.detail = "The model needs \(Catalog.bytes(need)) of the Mac's \(Catalog.bytes(mac))"
                + (free.map { ", and \(Catalog.bytes($0)) is free now." } ?? ".") + cache
        }
        return row
    }

    // MARK: Harnesses

    /// `held`: the Chat view could not follow the installed version (`HarnessUnread`).
    static func harness(_ harness: Harness, installed: String?, newest: String?, engine: any Engine, settings: String, project: Bool,
                        held: Bool = false) -> CheckRow {
        let id = "harness-" + harness.id
        guard harness.installed else {
            return CheckRow(id: id, verdict: .attention, title: "\(harness.name) is not installed", detail: "Install it, then check again.",
                            explanation: harness.install.isEmpty ? "" : "Install it in the Terminal app with: \(harness.install)")
        }
        if !harness.unavailable.isEmpty {
            return CheckRow(id: id, verdict: .attention, title: "\(harness.name) is not available", detail: harness.unavailable)
        }
        if !(engine.kind == .omlx && harness.integrated), let why = EngineRun.refusal(harness.id, on: engine) {
            return CheckRow(id: id, verdict: .attention, title: "\(harness.name) can't run on \(engine.name)", detail: why)
        }
        if held {
            return CheckRow(id: id, verdict: .attention, title: "The Chat view can't follow \(harness.name)" + (installed.map { " " + $0 } ?? ""),
                            detail: "New chats open in the terminal.", actions: [.tryChat(harness.id)])
        }
        if let installed, let newest, HarnessVersion.newer(newest, than: installed) {
            return CheckRow(id: id, verdict: .update, title: "\(harness.name) \(newest) is out", detail: "You have \(installed).",
                            actions: project && !harness.update.isEmpty ? [.update(harness.id)] : [])
        }
        let state = HarnessChecked.standing(harness.id, installed: installed, newest: newest)
        return CheckRow(id: id, verdict: .passed, title: harness.name + (installed.map { " " + $0 } ?? " is installed"),
                        detail: [state, settings].filter { !$0.isEmpty }.joined(separator: " "), value: "Installed")
    }

    /// Claude Code's settings files that send its chats elsewhere. See `ClaudeSettings`.
    static func claude(_ overrides: [ClaudeOverride], engine: String) -> [CheckRow] {
        overrides.map { found in
            CheckRow(id: "file-" + found.file, verdict: .attention, title: found.line, detail: found.effect(engine),
                     explanation: ClaudeOverride.why(engine) + " " + unread, actions: [.reveal(found.file), .open(found.file)])
        }
    }
    /// What the app reads of a harness's file and what it leaves.
    static let unread = "\(appName) reads only the names of the keys in this file, never their values, and never changes it."

    /// Codex's and OpenCode's files with a key that can send a chat elsewhere or change its window. Their values are not read,
    /// so a row says what the key can do, not what it does.
    static func files(_ files: [HarnessFile], harness: String, engine: any Engine) -> [CheckRow] {
        let mine = files.filter { $0.harness == harness }
        let integrated = engine.kind == .omlx && Harness.named(harness).integrated
        let all = Set(mine.flatMap(\.keys))
        let name = Harness.named(harness).name
        return mine.compactMap { file in
            var redirects: [String] = [], windows: [String] = [], models: [String] = []
            if harness == "codex" {
                // A profile that names a provider wins over the one Codex is started with. It counts only when a profile is chosen.
                let providers = file.keys.filter { $0.hasPrefix("profiles.") && $0.hasSuffix(".model_provider") }
                if all.contains("profile") && all.contains(where: { $0.hasPrefix("profiles.") && $0.hasSuffix(".model_provider") }) {
                    switch (file.keys.contains("profile"), !providers.isEmpty) {
                    case (true, true): redirects.append("a profile with its own model_provider")
                    case (true, false): redirects.append("profile")
                    case (false, true): redirects.append("model_provider in a profile")
                    case (false, false): break
                    }
                }
                // oMLX's launch sets no window over the file's; the app's recipe does, except in a profile.
                if integrated && file.keys.contains("model_context_window") { windows.append("model_context_window") }
                if file.keys.contains(where: { $0.hasPrefix("profiles.") && $0.hasSuffix(".model_context_window") }) {
                    windows.append("model_context_window in a profile")
                }
                if file.keys.contains("model_auto_compact_token_limit")
                    || file.keys.contains(where: { $0.hasPrefix("profiles.") && $0.hasSuffix(".model_auto_compact_token_limit") }) {
                    windows.append("model_auto_compact_token_limit")
                }
            } else {
                // oMLX starts OpenCode without naming the model, and writes its own provider into the global file. A project's
                // file is read over it.
                if integrated && file.project {
                    if file.keys.contains("model") { models.append("model") }
                    if file.keys.contains(where: { $0.hasPrefix("provider.omlx.options.baseURL") }) { redirects.append("provider.omlx.options.baseURL") }
                }
                if file.keys.contains("small_model") { models.append("small_model") }
            }
            let keys = redirects + windows + models
            guard !keys.isEmpty else { return nil }
            let effect: String
            if !redirects.isEmpty { effect = "\(name) may send this project's chats to another server than \(engine.name)." }
            else if !models.isEmpty {
                effect = models == ["small_model"] ? "\(name) may send some requests, such as a chat's title, to another model."
                    : "\(name) may start this project's chats with another model than the one chosen here."
            } else if windows.contains(where: { $0.hasPrefix("model_context_window") }) {
                effect = "\(name) may use another context window than \(engine.name) gives the model."
            } else { effect = "\(name) compacts at a limit of its own, not at the model's window." }
            let list = keys.count > 1 ? keys.dropLast().joined(separator: ", ") + " and " + keys[keys.count - 1] : keys[0]
            return CheckRow(id: "file-" + file.file, verdict: .attention, title: "\(file.name) sets \(list)", detail: effect,
                            explanation: "\(appName) starts \(name) with \(engine.name)'s address and the project's model, and "
                                + "\(name)'s own files are read over some of that. " + unread,
                            actions: [.reveal(file.file), .open(file.file)])
        }
    }

    // MARK: This Mac

    static func pressure(_ level: MemoryPressure, used: UInt64?, total: UInt64) -> CheckRow {
        let value = used.map { Catalog.share(Int(clamping: $0), of: Int(clamping: total)) } ?? ""
        switch level {
        case .normal:
            return CheckRow(id: "pressure", verdict: .passed, title: "Memory pressure is normal", detail: "macOS has memory to spare.", value: value)
        case .warning:
            return CheckRow(id: "pressure", verdict: .attention, title: "Memory pressure is high",
                            detail: "macOS is compressing memory to make room, and models answer slower.", value: value,
                            explanation: "Models that no chat uses still hold their memory. Unloading them, or closing programs, gives it back.")
        case .critical:
            return CheckRow(id: "pressure", verdict: .attention, title: "Memory pressure is critical",
                            detail: "macOS is short of memory and may stop programs, the engine among them.", value: value,
                            explanation: "Models that no chat uses still hold their memory. Unloading them, or closing programs, gives it back.")
        }
    }

    /// Keep to This Folder's fence, tried for this check.
    static func fence(_ trial: Fence.Trial?) -> CheckRow? {
        switch trial {
        case nil: nil
        case .held: CheckRow(id: "fence", verdict: .passed, title: "Keep to This Folder holds",
                             detail: "It was tried: a chat could write in its folder and nowhere else.")
        case .failed(let problem): CheckRow(id: "fence", verdict: .attention, title: "Keep to This Folder does not hold", detail: problem)
        }
    }
    /// Block Internet's sandbox, as it did when a chat last tried it in this run of the app. Nil when none has.
    static func block(_ trial: NetworkBlock.Trial?) -> CheckRow? {
        switch trial {
        case nil: nil
        case .held: CheckRow(id: "block", verdict: .passed, title: "Block Internet holds",
                             detail: "The sandbox was tried: a chat in it reached this Mac and nothing else.")
        case .failed(let problem): CheckRow(id: "block", verdict: .attention, title: "Block Internet is not available", detail: problem)
        }
    }
}

// MARK: What the checks ask

/// Everything a check asks outside the process. The checks of this window hand in their own.
struct CheckProbes: Sendable {
    /// Whether the engine answers, and how long it took.
    var health: @Sendable (any Engine) async -> (Catalog.State, Duration) = { engine in
        let clock = ContinuousClock(), start = clock.now
        let state = await engine.health()
        return (state, clock.now - start)
    }
    var catalog: @Sendable (any Engine, String) async -> Catalog = { await $0.catalog(for: $1) }
    var version: @Sendable (any Engine) async -> String? = { await EngineVersion.read($0) }
    /// The tool-call test. Nil request: the engine's address or key could not be told.
    var toolCall: @Sendable (ToolProbe.Request) async -> ToolProbe.Result = { await ToolProbe.send($0) }
    var request: @Sendable (any Engine, _ tool: String, _ model: String) -> ToolProbe.Request? = { ToolProbe.request(for: $0, tool: $1, model: $2) }
    var load: @Sendable (any Engine, String) async -> Outcome = { await $0.change(.load, $1) }
    var memory: @Sendable () -> (used: UInt64?, total: UInt64, pressure: MemoryPressure) = {
        (LoadReader.used(), ProcessInfo.processInfo.physicalMemory, LoadReader.pressure())
    }
    var claudeSettings: @Sendable (String?) -> [ClaudeOverride] = { ClaudeSettings.scan(project: $0) }
    var files: @Sendable (String?) -> [HarnessFile] = { HarnessConfigs.scan(project: $0) }
    var trial: @Sendable () -> NetworkBlock.Trial? = { NetworkBlock.trial }
    /// Keep to This Folder's fence, tried in throwaway folders.
    var fence: @Sendable () async -> Fence.Trial? = { await Fence.selfTest() }
}

// MARK: The window's model

/// Check Setup: what the window checks, and what it found.
@MainActor @Observable final class CheckSetupModel {
    let state: PickerState
    @ObservationIgnored let probes: CheckProbes
    private(set) var subject: CheckSubject
    private(set) var report: CheckReport?
    /// The rows whose explanation is open.
    var expanded: Set<String> = []
    /// An action under way, such as a load.
    private(set) var acting: CheckAction?
    /// What an action could not do, in a sentence.
    private(set) var fault = ""
    /// Brings the main window forward, for what is done there: an update, the launch options. The app sets it.
    @ObservationIgnored var front: () -> Void = {}
    /// Shows a file in Finder, or opens it. The checks replace them.
    @ObservationIgnored var reveal: (String) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: $0)]) }
    @ObservationIgnored var open: (String) -> Void = { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) }
    @ObservationIgnored private var run: Task<Void, Never>?
    /// The rounds of checks begun, so that an older one that ends late changes nothing.
    @ObservationIgnored private var round = 0
    /// The chat it was asked for, where that runs on another engine than its project's. Nil for the project's own.
    @ObservationIgnored private var chat: CheckedChat?
    /// The engine that is checked: the chat's, else the project's.
    private var engine: any Engine { chat?.engine ?? state.engine(for: subject.path) }
    /// Whether the window has been asked for once: until then it shows nothing of its own.
    @ObservationIgnored private var shown = false

    init(state: PickerState, probes: CheckProbes = CheckProbes()) {
        self.state = state
        self.probes = probes
        subject = state.checkSubject(path: state.selected?.path ?? "")
    }

    var running: Bool { run != nil }

    /// The projects to choose from, each with its own harness, in the sidebar's order, and the chats without a project also before
    /// there are any, where their page is shown. New projects when there is none.
    var subjects: [CheckSubject] {
        let paths = (state.unmade ? [state.path] : []) + state.projects.map(\.path)
        return paths.isEmpty ? [state.checkSubject(path: "")] : paths.map { state.checkSubject(path: $0) }
    }
    /// The harnesses the project can be checked with: those the engine finds installed, and its own.
    var harnesses: [Harness] {
        var found = (state.listed ?? []).filter { $0.installed && $0.unavailable.isEmpty }
        if !found.contains(where: { $0.id == subject.tool }) { found.insert(state.harness(subject.tool), at: 0) }
        return found
    }
    var label: String { subject.name + " · " + Harness.named(subject.tool).name }

    /// Checks another project, or this one with another harness, at once.
    func choose(path: String, tool: String? = nil) {
        let next = state.checkSubject(path: path, tool: tool)
        guard next != subject || report == nil else { return }
        chat = nil
        subject = next
        expanded = []
        fault = ""
        start()
    }
    /// The project and harness that a chat or the menu asks about. The menu asks for the selected project, or, with none
    /// selected, for the one the window shows already. `chat`: what the chat runs on, where its project's engine is another.
    func show(path: String?, tool: String?, chat: CheckedChat? = nil) {
        let next = state.checkSubject(path: path ?? state.selected?.path ?? (shown ? subject.path : ""), tool: tool ?? (path == nil && state.selected == nil && shown ? subject.tool : nil), chat: chat)
        self.chat = chat
        let first = !shown
        shown = true
        if first || next != subject || !running && (report.map { Date().timeIntervalSince($0.at) > 60 } ?? true) {
            subject = next
            expanded = []
            fault = ""
            start()
        }
    }
    /// Check Again. `after`: what is done first, such as a load.
    func start(testing: Bool = false, after: (@MainActor @Sendable () async -> Void)? = nil) {
        run?.cancel()
        round += 1
        let round = round
        run = Task { [weak self] in
            await after?()
            await self?.check(testing: testing, round: round)
            if self?.round == round { self?.run = nil }
        }
    }
    /// Waits for the checks under way. For the checks of this window.
    func settled() async { await run?.value }

    /// One round of checks. `testing`: the tool-call test is sent even for a model the engine says nothing of loading.
    func check(testing: Bool = false, round: Int? = nil) async {
        let round = round ?? self.round
        let subject = state.checkSubject(path: self.subject.path, tool: self.subject.tool, chat: chat)
        self.subject = subject
        let engine = engine, probes = probes, tool = subject.tool
        let harness = state.harness(tool)
        let place = Checks.place(local: engine.local, port: engine.port(),
                                 host: engine.target.flatMap { URL(string: $0.base)?.host })
        async let asked = probes.health(engine)
        async let versionAsked = probes.version(engine)
        let (health, elapsed) = await asked
        let version = await versionAsked
        let answered = Catalog.answered(health) && health != .auth && health != .invalid && health != .localOnly
        let catalog = answered ? await probes.catalog(engine, tool) : Catalog(state: health, engine: engine.name)
        guard !Task.isCancelled, round == self.round else { return }
        // Of an endpoint that has not answered yet nobody knows which harnesses can use it: that is no word against one.
        let known: any Engine
        if !answered, var silent = engine as? EndpointEngine, silent.settings.wires.isEmpty { silent.silent = true; known = silent } else { known = engine }
        // The harnesses' files are read off the main thread, as the project's details read Claude Code's.
        let folder = subject.project ? subject.path : nil
        let (overrides, files, memory) = await Task.detached { (probes.claudeSettings(folder), probes.files(folder), probes.memory()) }.value
        guard !Task.isCancelled, round == self.round else { return }
        let loads = engine.has(.loadUnload)
        let model = catalog.model(subject.model)
        let route = ToolProbe.route(for: tool, kind: engine.kind, wires: engine.target?.wires ?? .all)
        let startable = engine.kind == .omlx && harness.integrated || EngineRun.refusal(tool, on: known) == nil

        let fenced = await probes.fence()
        guard !Task.isCancelled, round == self.round else { return }

        // Why what needs the engine was not checked.
        let keyless = (engine as? EndpointEngine)?.trouble
        let unasked = health == .offline || health == .timeout ? "\(engine.name) did not answer."
            : health == .auth ? "\(engine.name) \(keyless == nil ? "refused the key" : "wants a key")." : "\(engine.name) can't be used."
        var engineRows = [Checks.engine(health, name: engine.name, place: place, elapsed: elapsed, version: version, keyless: keyless)]
        // Nothing answers while Splash has no model, and nothing is wrong with that.
        if health == .ready, let splash = engine as? SplashEngine, splash.idle {
            (engineRows[0].title, engineRows[0].detail) = ("Splash is on this Mac", "It has no model now, and starts with a chat's.")
        }
        var modelRows: [CheckRow] = []
        let ready = catalog.state == .ready || catalog.state == .loading
        if ready {
            engineRows.append(Checks.model(subject.model, in: catalog, harness: harness.name, engine: engine.name, loads: loads))
        } else if answered {
            engineRows.append(CheckRow(id: "model", verdict: .attention, title: "\(engine.name) lists no models", detail: catalog.message + "."))
        } else {
            engineRows.append(CheckRow(id: "model", verdict: .unchecked, title: subject.model.isEmpty ? "The model was not checked" : "\(subject.model) was not checked",
                                       detail: unasked))
        }
        // The test is sent only for a model that is in memory already, or when the person asked for it.
        let test: Bool
        if let model, ready, !model.blocked, startable {
            test = model.loaded || testing && (model.served || model.cloud || !loads)
            modelRows.append(Checks.toolCalls(nil, model: model, engine: engine.name, harness: harness.name, route: route, loads: loads, busy: test))
            if let window = Checks.window(tool: tool, engine: engine, catalog: catalog, model: model.id, options: subject.options,
                                          claude: tool == "claude" ? overrides : [], files: files) {
                modelRows.append(Checks.window(window, harness: harness.name, engine: engine.name, loaded: model.loaded, project: subject.project))
            }
            if let row = Checks.memory(model, catalog: catalog, engine: engine.name, used: memory.used, total: memory.total) { modelRows.append(row) }
        } else {
            test = false
            let why = !answered ? unasked
                : !startable ? "\(harness.name) can't run on \(engine.name)."
                : model == nil ? "There is no model to check." : "The model can't be used with \(harness.name)."
            modelRows.append(CheckRow(id: "tools", verdict: .unchecked, title: "Tool calls, the window and memory were not checked", detail: why))
        }

        let macRows = [Checks.pressure(memory.pressure, used: memory.used, total: memory.total)] + [Checks.block(probes.trial()), Checks.fence(fenced)].compactMap { $0 }
        func sections(_ harnessRows: [CheckRow]) -> [CheckSection] {
            [CheckSection(title: "Engine", rows: engineRows), CheckSection(title: "Model", rows: modelRows),
             CheckSection(title: "Harnesses", rows: harnessRows), CheckSection(title: "This Mac", rows: macRows)]
        }
        let pending = CheckRow(id: "harness-" + tool, verdict: .unchecked, title: harness.name, detail: "Reading its version…", busy: true)
        report = CheckReport(subject: subject, engine: engine.name, sections: sections([pending]), at: Date())

        // The test goes out while the harnesses' versions are read.
        let request = test ? model.flatMap { probes.request(engine, tool, $0.id) } : nil
        async let tested = Self.send(test, request, probes)
        // The harnesses: the project's own first, then any other installed one with an update or a file to look at.
        var shown = [harness]
        if engine.kind == state.engine.kind {
            shown += (state.listed ?? []).filter { $0.installed && $0.unavailable.isEmpty && $0.id != tool }
        }
        let state = state
        // The project's harness is asked its version again each time, as after an update in Terminal; the others as
        // the project's details ask them, at most every six hours.
        await withTaskGroup(of: Void.self) { group in
            for item in shown where item.installed { group.addTask { await state.checkVersion(of: item, fresh: item.id == tool) } }
        }
        guard !Task.isCancelled, round == self.round else { return }
        var harnessRows: [CheckRow] = []
        for item in shown {
            let settings: [CheckRow] = switch item.id {
            case "claude": Checks.claude(overrides, engine: engine.name)
            case "codex", "opencode": Checks.files(files, harness: item.id, engine: engine)
            default: []
            }
            let note = !["claude", "codex", "opencode"].contains(item.id) || !settings.isEmpty ? ""
                : item.id == "claude" ? "No settings file sends its chats elsewhere." : "No settings file of its own changes where its chats go."
            let row = Checks.harness(item, installed: state.installedVersions[item.id], newest: state.newestVersions[item.id], engine: known,
                                     settings: note, project: subject.project || state.selected != nil,
                                     held: state.unreadHarnesses.holds(item.id, installed: state.installedVersions[item.id]))
            guard item.id == tool || row.verdict != .passed || !settings.isEmpty else { continue }
            harnessRows.append(row)
            harnessRows += settings
        }
        report = CheckReport(subject: subject, engine: engine.name, sections: sections(harnessRows), at: Date())

        guard let result = await tested, let model else { return }
        guard !Task.isCancelled, round == self.round else { return }
        replace(Checks.toolCalls(result, model: model, engine: engine.name, harness: harness.name, route: route, loads: loads))
    }
    /// The tool-call test, when it is to be sent. A request that could not be made is a test that could not reach the engine.
    private nonisolated static func send(_ test: Bool, _ request: ToolProbe.Request?, _ probes: CheckProbes) async -> ToolProbe.Result? {
        guard test else { return nil }
        guard let request else { return .unreachable }
        return await probes.toolCall(request)
    }
    private func replace(_ row: CheckRow) {
        guard var report else { return }
        for index in report.sections.indices {
            if let at = report.sections[index].rows.firstIndex(where: { $0.id == row.id }) { report.sections[index].rows[at] = row }
        }
        self.report = report
    }

    // MARK: What the rows offer

    func perform(_ action: CheckAction) {
        fault = ""
        switch action {
        case .load(let id), .loadAndTest(let id):
            acting = action
            let engine = engine, probes = probes
            start { [weak self] in
                // On Splash the model of a chat at work would go for this one.
                let outcome = if let why = self?.state.splashHolds(id, on: engine) { Outcome.failed(why) } else { await probes.load(engine, id) }
                guard let self else { return }
                // The window's own list learns of it too.
                if engine.identity == self.state.engine.identity { await self.state.refresh() }
                self.acting = nil
                if case .failed(let why) = outcome { self.fault = why }
            }
        case .test: start(testing: true)
        case .update(let id):
            guard let project = project() else { return }
            front()
            state.select(project)
            state.requestUpdate(state.harness(id))
        case .tryChat(let id):
            state.unreadHarnesses.tryAgain(id)
            start()
        case .window(let size):
            guard subject.project else { return }
            let text = Checks.codexOptions(subject.options, window: size)
            state.keepOptions(text, path: subject.path, harness: subject.tool)
            expanded = []
            start { [state] in await state.settled() }
        case .launchOptions:
            guard let project = project() else { return }
            front()
            state.select(project)
            if state.tool == subject.tool { state.show(.options) }
        case .reveal(let path): reveal(path)
        case .open(let path): open(path)
        }
    }
    /// The project the main window shows for an update or the launch options: the one checked, else the one selected there.
    private func project() -> Project? {
        state.projects.first { $0.path == subject.path } ?? state.selected
    }
    /// "Last checked just now", "Last checked at 14:05".
    func checked(at now: Date) -> String {
        if running && report?.busy != false { return "Checking…" }
        guard let at = report?.at else { return "" }
        if now.timeIntervalSince(at) < 60 { return "Last checked just now" }
        return "Last checked at " + at.formatted(date: Calendar.current.isDate(at, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
    }
}

extension PickerState {
    /// One project as Check Setup checks it: its engine, harness, model and launch options. New projects when `path` is empty.
    /// `chat`: the engine and the model of a chat that runs on another engine than the project's, in their place.
    func checkSubject(path: String, tool asked: String? = nil, chat: CheckedChat? = nil) -> CheckSubject {
        let kind = path.isEmpty ? store.engine : store.engine(for: path)
        let tool = asked ?? (path.isEmpty ? fallbackTool : uses[path] ?? fallbackTool)
        let models = kind == engine.kind ? saved : store.savedModels(kind) ?? [:]
        let model = models[path] ?? (kind == .omlx ? store.config["MODEL"] ?? "" : "")
        let name = path.isEmpty ? "new projects" : Project(path: path).name
        return CheckSubject(path: path, name: name, tool: tool, kind: chat?.engine.kind ?? kind, model: chat?.model ?? model,
                            options: path.isEmpty ? "" : extras[Store.optionsKey(path, tool)] ?? "", chat: chat?.engine.identity ?? "")
    }
}
