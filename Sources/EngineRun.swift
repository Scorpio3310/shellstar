import Foundation

/// The helper standing in for `omlx-cli` for every engine but oMLX, and on oMLX for the harnesses that oMLX has no
/// integration for. The Terminal menu and the window run `Launcher --run <engine>` with what they would hand
/// `omlx-cli`: `start`, `launch list`, or `launch <harness> --model <id> [options] [-- words]`. A launch is worked out
/// here, and the helper then becomes the program that runs the harness, so the chat runs in the process it was started in.
enum EngineRun {
    /// What one run of the helper comes to.
    enum Step: Equatable {
        /// Text for the terminal and the exit status. Status 0 prints to standard output, any other to standard error.
        case say(String, Int32)
        /// The program to become, by its whole path, its arguments after its own name, and the whole environment.
        case become(String, [String], [String: String])
        /// A harness of the Chat view that is not started, as its setup cannot be made safe: the mark for the app, on
        /// standard output, which the app reads in order with the end, and the text for a person, on standard error.
        /// The exit status is the launcher's for a chat that could start nothing.
        case refuse(String, String)
    }

    /// A launch as `omlx-cli` takes it.
    struct Launch: Equatable {
        var tool: String
        var model: String
        /// The launcher's own options, which stand before `--`.
        var options: [String] = []
        /// What goes to the harness as it is.
        var words: [String] = []
        /// `launch <harness> --model <id> [options] [-- words]`, the words after "launch".
        static func parse(_ args: [String]) -> Launch? {
            guard let tool = args.first, Harness.valid(tool) else { return nil }
            var rest = Array(args.dropFirst()), options: [String] = [], words: [String] = [], model: String?
            if let cut = rest.firstIndex(of: "--") {
                words = Array(rest[(cut + 1)...])
                rest = Array(rest[..<cut])
            }
            var index = 0
            while index < rest.count {
                if rest[index] == "--model", index + 1 < rest.count { model = rest[index + 1]; index += 2; continue }
                options.append(rest[index])
                index += 1
            }
            guard let model, !model.isEmpty, printable(model), !model.hasPrefix("-") else { return nil }
            return Launch(tool: tool, model: model, options: options, words: words)
        }
    }

    /// How a harness is started on an engine: the program, its arguments, and the variables it gets beside the chat's.
    struct Plan: Equatable {
        var program: String
        var arguments: [String]
        var environment: [String: String] = [:]
        /// Variables the chat has that the harness must not get, because they would send it elsewhere.
        var removed: [String] = []
    }

    /// The most a reply may take of the context window, so that a long conversation still has room for one.
    /// Claude Code's own default is far more than a small window holds, and it then fails with "Prompt is too long".
    static func output(_ context: Int) -> Int { max(1024, min(context / 4, 32000)) }

    /// How many of a Claude Code workflow's agents work at once on this Mac's engine: one GPU answers them all, and each
    /// has a prompt of its own to be read and kept. Claude Code itself runs up to 16. `places`: how many requests the engine
    /// answers at once, where it says. Subagents outside a workflow are not counted: Claude Code has no limit for those that
    /// holds with ultracode on. The launcher script has the same steps for oMLX (`agents_at_once`).
    static func agents(memory: UInt64 = ProcessInfo.processInfo.physicalMemory, places: Int? = nil) -> Int {
        let gigabytes = memory >> 30, most = gigabytes <= 32 ? 1 : gigabytes <= 64 ? 2 : 4
        return max(1, min(most, places ?? most))
    }
    static let agentsVariable = "CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS"

    /// Why a harness cannot run on an engine. Nil when it can. `benchmark`: for a run of the Harness Benchmark, which
    /// reaches the engine through the benchmark's proxy with a token of the run's (see `Recipe.refusal`).
    ///
    /// `door`: the chat reaches the engine by its own door (`EngineDoor`), with a key for that alone. Then the app starts the harness itself on
    /// oMLX too: oMLX's launcher would write the door's address, which goes with the chat, into the harness's own files.
    static func refusal(_ tool: String, on engine: any Engine, benchmark: Bool = false, door: Bool = false) -> String? {
        // Ollama's own launcher sets Claude Code up without a file of Claude Code's.
        if engine.kind == .ollama && tool == "claude" { return nil }
        // oMLX's own launcher starts the harnesses it has an integration for, and only those.
        if !door, engine.kind == .omlx, Harness.named(tool).integrated {
            return "\(engine.name) starts \(Harness.named(tool).name) with its own launcher."
        }
        // Without an address to send chats to, whatever the server answers, a harness that has no recipe has none.
        guard let target = engine.target else {
            return Recipe.refusal(tool, target: Recipe.Target(base: "", name: engine.name), benchmark: benchmark, door: door)
        }
        return Recipe.refusal(tool, target: target, benchmark: benchmark, door: door)
    }

    /// The plan for one launch. `context` is the model's context window, when it is known, and `models` every
    /// model of the engine with its own. Files a recipe needs go in `folder`, the app's own.
    static func plan(_ launch: Launch, on engine: any Engine, context: Int?, models: [(id: String, limit: Int?)] = [],
                     folder: URL, environment: [String: String], benchmark: Bool = false, door: URL? = nil, known: String? = nil, profiles: [ModelProfile] = [],
                     codex: String? = nil, theirs: () -> [OrderedJSON] = { [] }) -> Result<Plan, Refusal> {
        if let why = refusal(launch.tool, on: engine, benchmark: benchmark, door: door != nil) { return .failure(Refusal(why)) }
        switch (engine.kind, launch.tool) {
        case (.ollama, "claude") where (engine as? OllamaEngine)?.proxied != true && launch.options.isEmpty:
            // Ollama's own launcher sets Claude Code up as oMLX's does and changes no file of Claude Code's.
            // It gives no reply limit and no patience for a slow first answer, so those come from here. It has no word for
            // a model for each of Claude Code's tiers or for messages between sessions, so a folder that asks for those
            // (Launch Options) gets the app's own recipe.
            guard let ollama = OllamaEngine.program(environment) else {
                return .failure(Refusal("Ollama's command-line tool isn't on the PATH. Install Ollama, then try again."))
            }
            var values = ["API_TIMEOUT_MS": "3000000", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"]
            if let context, (environment["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] ?? "").isEmpty {
                values["CLAUDE_CODE_MAX_OUTPUT_TOKENS"] = String(output(context))
            }
            // Ollama tells Claude Code the window only of a model that has one of its own (`num_ctx`).
            if let context { values["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] = String(context) }
            if let base = (engine as? OllamaEngine)?.base, let host = base.host, let port = base.port {
                values["OLLAMA_HOST"] = listening(host, port)
            }
            return .success(Plan(program: ollama, arguments: ["launch", "claude", "--model", launch.model]
                                 + (launch.words.isEmpty ? [] : ["--"] + launch.words), environment: values,
                                 removed: ClaudeSettings.providers))
        default:
            guard var target = engine.target else {
                return .failure(Refusal("\(Harness.named(launch.tool).name) can't be set up for \(engine.name)."))
            }
            var launch = launch
            target.known = known
            if door != nil, let omlx = engine as? OMLXEngine {
                // As oMLX's launcher names it: Codex lists the conversations of one provider together, and OpenCode 2 goes on with one on the
                // provider it began on, and Mistral Vibe on the model by its name there.
                if ["codex", "opencode", "vibe"].contains(launch.tool) { target.provider = "omlx" }
                // Claude Code's models by its tiers, where the launch doesn't say them: those of oMLX's settings.
                for (role, id) in launch.tool == "claude" ? omlx.door?.roles ?? [] : [] where !launch.options.contains("--" + role.lowercased()) {
                    launch.options += ["--" + role.lowercased(), id]
                }
            }
            do {
                return .success(try Recipe.plan(launch, target: target, context: context, models: models, folder: folder,
                                                environment: environment, benchmark: benchmark, door: door, profiles: profiles, codex: codex, theirs: theirs))
            } catch let refusal as Refusal {
                return .failure(refusal)
            } catch {
                return .failure(Refusal("\(appName) could not write its settings for \(Harness.named(launch.tool).name): \(error.localizedDescription)"))
            }
        }
    }
    struct Refusal: Error, Equatable {
        let text: String
        init(_ text: String) { self.text = text }
    }

    /// Set to 1 by the launcher script for a chat that starts with Block Internet.
    static let fencedVariable = "SHELLSTAR_FENCED"
    /// Why a launch with Block Internet cannot go on: a model it names runs elsewhere. That is the chat's model, or one for
    /// a tier (`--haiku`) or in the harness's own words, as `-m name`, `--model=name`, `-m provider/name` or
    /// `-c model="name"`. One the person chooses later, with `/model` in the harness, is not seen here.
    static func away(_ launch: Launch, in catalog: Catalog, on kind: EngineKind) -> String? {
        // Each word, what follows a "=" in it, and that without the provider in front.
        let names = ([launch.model] + launch.options + launch.words).flatMap { word in
            [word] + word.split(separator: "=").dropFirst().map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }
        }.flatMap { name in [name] + (name.firstIndex(of: "/").map { [String(name[name.index(after: $0)...])] } ?? []) }
        for name in names {
            // Ollama takes a name without its tag for the latest.
            if let why = (catalog.model(name) ?? catalog.model(name + ":latest"))?.offlineRefusal { return why }
        }
        // It also runs a cloud model that its list does not have yet, by the tag they all carry.
        guard kind == .ollama else { return nil }
        for name in names where OllamaEngine.cloud(name) {
            return Model(id: name, alias: "", loaded: false, loading: false, favorite: false, limit: nil, reason: "", blocked: false,
                         estimated: false, remote: "ollama.com").offlineRefusal
        }
        return nil
    }

    /// The list `omlx-cli launch list` prints. Each harness is installed when its program is on the `PATH`, which
    /// is the account's shell's: that shell asks. One the engine cannot start says why, where oMLX would say
    /// whether it is installed. On oMLX it lists only the harnesses that oMLX has no integration for: `omlx-cli launch list`
    /// lists the others, and whoever asks reads both.
    static func list(_ engine: any Engine, find: (String) -> String?) -> String {
        var lines = ["Available integrations:"]
        for harness in Harness.known where engine.kind != .omlx || !harness.integrated {
            let state = refusal(harness.id, on: engine).map { "(unavailable: \($0.filter { $0 != "(" && $0 != ")" }))" }
                ?? (find(harness.id) == nil ? "(not installed)" : "(installed)")
            lines.append("  \(harness.id.padding(toLength: max(12, harness.id.count), withPad: " ", startingAt: 0)) \(harness.name) \(state)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The variables with the launcher script's stand-in for the harness off the `PATH`: what is kept of a harness's program
    /// is kept by the program itself, and a stand-in is a new one at every start (`stand_in` in Shellstar.command).
    static func beyondStandIn(_ values: [String: String]) -> [String: String] {
        guard let path = values["PATH"] else { return values }
        let rest = path.split(separator: ":", omittingEmptySubsequences: false).filter { !($0.split(separator: "/").last ?? "").hasPrefix("shellstar-start.") }
        return values.merging(["PATH": rest.joined(separator: ":")]) { $1 }
    }

    /// A program on the `PATH`, by its whole path.
    static func find(_ name: String, in values: [String: String] = env) -> String? {
        if name.hasPrefix("/") { return fm.isExecutableFile(atPath: name) ? name : nil }
        for folder in (values["PATH"] ?? "/usr/bin:/bin").split(separator: ":") where folder.hasPrefix("/") {
            let path = (String(folder) as NSString).appendingPathComponent(name)
            var directory: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &directory), !directory.boolValue, fm.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// The custom endpoint's key for `--run`: the one in `SHELLSTAR_ENGINE_KEY` when whoever started it gave one, as
    /// a benchmark run does, or the one the app gives a process in a chat of its own. Nil when neither is there.
    static func key(store: Store, environment: [String: String]) -> String? {
        if let given = environment[Recipe.keyVariable], !given.isEmpty, given != Recipe.noKey { return given }
        // The app's is for the server that it started the chat on. The settings may name another by now, on this Mac too.
        guard let answer = HookAsk.answer(socket: HookControl.socket(in: store)), let server = answer.server, server == EndpointSettings.read(store)?.account else { return nil }
        return answer.key
    }
    /// The engine as a benchmark run reaches it: the benchmark's proxy, which `SHELLSTAR_BENCH_PROXY` names, with the
    /// run's token as its key. The proxy forwards what a harness asks of a model, and the few reads of Ollama's or the
    /// endpoint's own that this helper makes. Nil outside a run, and for an address that is not this Mac's.
    static func proxied(_ engine: any Engine, environment: [String: String]) -> (any Engine)? {
        guard let text = environment[BenchEngine.proxyVariable], let url = URL(string: text), url.scheme == "http", let host = url.host,
              ServerLink.loopback(host), let port = url.port, (1 ... 65535).contains(port), url.path.isEmpty, url.query == nil,
              url.user == nil else { return nil }
        let key = environment[Recipe.keyVariable] ?? ""
        switch engine {
        case let ollama as OllamaEngine:
            return OllamaEngine(base: url, helper: ollama.helper, folder: ollama.folder, token: key)
        case let endpoint as EndpointEngine:
            var settings = endpoint.settings
            settings.url = text
            settings.confirmed = ""
            return EndpointEngine(settings: settings, key: key, helper: endpoint.helper, live: endpoint.live)
        case let splash as SplashEngine:
            var copy = splash
            copy.door = (url, key)
            return copy
        default:
            return nil
        }
    }

    /// The engine as a chat with a door of its own reaches it (`EngineDoor`): at the door, with the chat's key. Nil for any other chat.
    static func doored(_ engine: any Engine, environment: [String: String]) -> (any Engine)? {
        guard let text = environment[EngineDoor.variable] else { return nil }
        if let omlx = engine as? OMLXEngine {
            // Not oMLX itself, whatever is the matter with the door's settings: there it has nothing to start on.
            guard let folder = environment[EngineDoor.folderVariable], folder.hasPrefix("/"),
                  let settings = try? LocalSettings.read(URL(fileURLWithPath: folder).appendingPathComponent(EngineDoor.settings), base: LocalSettings.location().base), !settings.token.isEmpty
            else { return OMLXEngine(cli: omlx.cli, door: LocalSettings(port: 0)) }
            return OMLXEngine(cli: omlx.cli, door: settings)
        }
        return proxied(engine, environment: [BenchEngine.proxyVariable: text, Recipe.keyVariable: environment[Recipe.keyVariable] ?? ""])
    }

    /// Said after a refused key when the app gave none, as in Terminal or with the app closed.
    static let keylessNote = "Shellstar gives the endpoint's key only to chats in its own window."

    /// What `--run <engine> …` comes to. `keyless`: the endpoint's key could not be had.
    /// `here`: the folder the helper was started in, the chat's.
    static func step(_ args: [String], engine given: any Engine, store: Store, environment initial: [String: String], keyless: Bool = false,
                     here: String = fm.currentDirectoryPath) async -> Step {
        var environment = initial
        // Whether the chat's sandbox keeps this program and the harness off the internet, from the launcher script. Nobody
        // after this is told.
        let fenced = environment.removeValue(forKey: fencedVariable) == "1"
        let run = proxied(given, environment: environment), benchmark = run != nil
        // The server itself is started where it is.
        let own = run == nil && args.first == "launch" ? Self.doored(given, environment: environment) : nil
        let door = own == nil ? nil : environment[EngineDoor.folderVariable].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
        let known = own == nil ? nil : environment[EngineDoor.knownVariable].flatMap { $0.isEmpty ? nil : $0 }
        let kept = environment.removeValue(forKey: SplashEngine.keptVariable) == "1"
        for name in [EngineDoor.variable, EngineDoor.folderVariable, EngineDoor.knownVariable] { environment[name] = nil }
        var engine = run ?? own ?? given
        if let endpoint = engine as? EndpointEngine { engine = await endpoint.examined() }
        switch args.first {
        case "start" where engine.kind == .omlx:
            return .say("\(engine.name) is started by its own tool.", 1)
        case "start":
            return await start(engine, store: store, environment: environment)
        case "launch" where args.count == 2 && args[1] == "list":
            return .say(list(engine) { find($0, in: environment) }, 0)
        case "launch":
            guard let launch = Launch.parse(Array(args.dropFirst())) else { return .say("Usage: launch <harness> --model <id> [-- arguments]", 2) }
            // The Chat view's OpenCode asks as its composer says, after what the person's shell files set. See `OpenCodeRules.guarded`.
            var rules: String?
            if OpenCodeRules.guards(launch.tool, words: launch.words) {
                guard let guarded = OpenCodeRules.guarded(environment, folder: here) else { return OpenCodeRules.refusal }
                environment = guarded
                rules = guarded[BrowserWiring.opencodeVariable]
            }
            // Splash has one model at a time, which has to be this one before the harness is told of it.
            if let splash = engine as? SplashEngine, !benchmark, let why = await splash.arrives(launch.model, kept: kept) { return .say(why, 1) }
            var catalog = await engine.catalog(for: launch.tool)
            guard catalog.state == .ready else { return .say(catalog.message + (keyless && catalog.state == .auth ? ". " + keylessNote : ""), 1) }
            // The engine runs outside that sandbox: a cloud model's prompts would leave the Mac all the same.
            if fenced, let why = away(launch, in: catalog, on: engine.kind) { return .say(why, 1) }
            // An unloaded model's window can be an estimate: Ollama's, when another started it, depends on what
            // that one was told. A harness told too small a window compacts without end, and one told too large
            // a window is cut off without a word. Loaded, the engine says the window it gave, so the model is
            // loaded first: its first request would load it anyway.
            if let estimate = catalog.model(launch.model), estimate.estimated, !estimate.loaded,
               engine.capabilities.contains(.loadUnload), await engine.prepare(estimate.id) == .done {
                let again = await engine.catalog(for: launch.tool)
                if again.state == .ready { catalog = again }
            }
            let model = catalog.model(launch.model)
            if let model, model.blocked { return .say("\(launch.model) is unavailable on \(engine.name): \(model.reason).", 1) }
            if let why = refusal(launch.tool, on: engine, benchmark: benchmark, door: door != nil) { return .say(why, 1) }
            guard find(launch.tool, in: environment) != nil else {
                return .say("\(Harness.named(launch.tool).name) is not installed.", 127)
            }
            // Codex learns of the engine's models from a catalog, which needs its own instructions: read once for each
            // Codex, and kept in the app's folder (see `CodexCatalog`). Not for a benchmark run, which writes its own.
            var codex: String?
            if launch.tool == "codex", !benchmark, let program = find("codex", in: beyondStandIn(environment)) {
                codex = await CodexCatalog.instructions(program: program, folder: store.dir, environment: environment)
            }
            switch plan(launch, on: engine, context: model?.limit, models: catalog.models.map { ($0.id, $0.limit) },
                        folder: store.dir, environment: environment, benchmark: benchmark, door: door, known: known, profiles: ModelProfile.all(catalog), codex: codex,
                        theirs: { OpenCodeRules.files(folder: here, environment: environment) }) {
            case .failure(let refusal): return .say(refusal.text, 1)
            case .success(let plan):
                guard let program = find(plan.program, in: environment) else { return .say("\(plan.program) isn't on the PATH.", 127) }
                var values = environment
                for key in plan.removed { values[key] = nil }
                values.merge(plan.environment) { $1 }
                // A model on another computer, or in Ollama's cloud, is not this Mac's to spare. A benchmark measures the harness as it is.
                if launch.tool == "claude", !benchmark, engine.local, model?.cloud != true, (values[agentsVariable] ?? "").isEmpty {
                    values[agentsVariable] = String(agents(places: await engine.places()))
                }
                // The recipe writes OpenCode's configuration again: the guarded rules go back in their order.
                if let rules {
                    guard let written = values[BrowserWiring.opencodeVariable], let kept = OpenCodeRules.restored(written, rules: rules)
                    else { return OpenCodeRules.refusal }
                    values[BrowserWiring.opencodeVariable] = kept
                }
                return .become(program, plan.arguments, values)
            }
        default:
            return .say("Usage: --run <engine> start | launch list | launch <harness> --model <id> [-- arguments]", 2)
        }
    }

    // MARK: Starting a server

    /// `OLLAMA_HOST` for an address. One of IPv6 goes in brackets, or its last part would read as the port.
    static func listening(_ host: String, _ port: Int) -> String { "\(host.contains(":") ? "[\(host)]" : host):\(port)" }

    /// Starts the engine's server, unless it answers already, and waits for it to answer.
    static func start(_ engine: any Engine, store: Store, environment: [String: String]) async -> Step {
        if await engine.catalog(for: Harness.standard).state != .offline { return .say("", 0) }
        if engine.kind == .splash { return .say("Splash is not installed. It is to be had at \(engine.source.absoluteString)", 1) }
        guard let ollama = engine as? OllamaEngine else { return .say("\(engine.name) is not started by \(appName).", 1) }
        guard let program = OllamaEngine.program(environment) else { return .say("Ollama is not installed.", 1) }
        var values = environment
        values["OLLAMA_HOST"] = listening(ollama.base.host ?? "127.0.0.1", ollama.base.port ?? OllamaEngine.standardPort)
        // A context window that a person set themselves stays theirs.
        let context = Int(values["OLLAMA_CONTEXT_LENGTH"] ?? "") ?? OllamaEngine.context
        values["OLLAMA_CONTEXT_LENGTH"] = String(context)
        let logs = homeURL.appendingPathComponent("Library/Logs/\(appName)")
        try? fm.createDirectory(at: logs, withIntermediateDirectories: true)
        let log = logs.appendingPathComponent("ollama.log")
        setAside(log)
        guard let pid = detach(program, ["serve"], environment: values, log: log.path) else {
            return .say("Ollama could not be started.", 1)
        }
        try? Data("\(pid) \(context) \(ollama.base.port ?? OllamaEngine.standardPort)\n".utf8)
            .write(to: store.file(OllamaEngine.note), options: .atomic)
        for _ in 0 ..< 60 {
            try? await Task.sleep(for: .milliseconds(250))
            if await engine.catalog(for: Harness.standard).state != .offline { return .say("", 0) }
        }
        return .say("Ollama did not answer after it was started.", 1)
    }

    /// A log that has grown past `limit` begins anew, and the one before it stays beside it, as `ollama.log.1`.
    static func setAside(_ log: URL, limit: Int = 5 << 20) {
        guard let size = (try? fm.attributesOfItem(atPath: log.path)[.size]) as? NSNumber, size.intValue > limit else { return }
        let before = log.appendingPathExtension("1")
        try? fm.removeItem(at: before)
        try? fm.moveItem(at: log, to: before)
    }

    /// In the environment of an engine that the app or the launcher in a chat has started, and of all that it starts: it is
    /// known by that from its first moment, whatever its file is called and whether anybody saw it start (`ProcessKin`).
    static let mark = "SHELLSTAR_STARTED_ENGINE=1"
    /// Starts an engine in a session of its own, so that it outlives whoever started it, with its output in `log`.
    static func detach(_ program: String, _ arguments: [String], environment: [String: String], log: String) -> pid_t? {
        var attributes: posix_spawnattr_t? = nil
        var actions: posix_spawn_file_actions_t? = nil
        posix_spawnattr_init(&attributes)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawnattr_destroy(&attributes); posix_spawn_file_actions_destroy(&actions) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                     | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        // It starts from a thread of the concurrency pool, whose signals are blocked: the program gets none blocked.
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        let argv = ([program] + arguments).map { strdup($0) } + [nil]
        let envp = (ChatEnvironment.list(environment).filter { $0 != mark } + [mark]).map { strdup($0) } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, program, &actions, &attributes, argv, envp) == 0 else { return nil }
        return pid
    }

    /// No signal blocked on the calling thread, before it becomes another program.
    static func unblockSignals() {
        var none = sigset_t()
        sigemptyset(&none)
        pthread_sigmask(SIG_SETMASK, &none, nil)
    }

    /// Prints or becomes what a step says. It does not return.
    static func perform(_ step: Step) -> Never {
        switch step {
        case .say(let text, let status):
            if !text.isEmpty { fputs(text.hasSuffix("\n") ? text : text + "\n", status == 0 ? stdout : stderr) }
            exit(status)
        case .become(let program, let arguments, let values):
            let argv = ([program] + arguments).map { strdup($0) } + [nil]
            let envp = ChatEnvironment.list(values).map { strdup($0) } + [nil]
            // The step was worked out on a thread of the concurrency pool, whose signals are blocked, and a program keeps
            // the mask of the thread that becomes it. With SIGCHLD blocked Goose never hears that a command it ran has
            // ended, and leaves it running for good; with HUP and TERM blocked no harness hears the app stop it.
            unblockSignals()
            FileMask.giveBack()
            execve(program, argv, envp)
            fputs("Could not start \(program): \(String(cString: strerror(errno)))\n", stderr)
            exit(127)
        case .refuse(let mark, let text):
            print(mark)
            fflush(stdout)
            fputs(text + "\n", stderr)
            // The launcher's status for a chat that could start nothing (`OpenChat.unstarted`).
            exit(78)
        }
    }
}
