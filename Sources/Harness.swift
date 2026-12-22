import Foundation

/// A program that oMLX starts in a folder, set up to talk to one of its models: Claude Code, Codex,
/// OpenCode and the like. oMLX calls them integrations, and it alone knows how each is configured.
/// What the launcher has to know on top of that is here: how one is asked to go on with an earlier
/// conversation, what it needs of a model, and how it is installed.
struct Harness: Identifiable, Equatable, Sendable {
    /// What `omlx-cli launch` takes.
    let id: String
    /// What oMLX calls it.
    var name: String
    /// Arguments for the program itself that go on with the newest conversation in the folder.
    /// Empty when it has no such way.
    var continues: [String] = []
    /// Arguments that open the program's own list of earlier conversations. Empty when it has none.
    var resumes: [String] = []
    /// Arguments that open one conversation, and stand before its id. Empty when it has no such way,
    /// or when the launcher cannot know a conversation's id. When the last of them ends in "=", the id
    /// is written in the same word, as in `--resume=<id>`.
    var opens: [String] = []
    /// The smallest context window it takes, in tokens.
    var minimum: Int? = nil
    /// How oMLX says it is installed.
    var install = ""
    /// Whether oMLX found it. True until oMLX has been asked.
    var installed = true
    /// Why the engine cannot start it, as the engine's launcher says. Empty when it can.
    var unavailable = ""
    /// Whether a chat can start with it: it is installed, and the engine can set it up.
    var usable: Bool { installed && unavailable.isEmpty }
    /// Its name in a menu: said to be not available, when the engine cannot set it up.
    var menuTitle: String { unavailable.isEmpty ? name : name + " (not available)" }
    /// The program's own command that brings it up to date, as it is typed: the program first.
    /// Empty when it has none. The same program says which version it is, asked with `--version`.
    var update: [String] = []
    /// Its package in the npm registry, which says what the newest version is. Empty when it is not there.
    var package = ""
    /// What is typed in it to have it shorten its conversation into a summary and go on from there, freeing
    /// context. Empty when the launcher does not know it for certain: a command it does not have would be
    /// sent to the model as a prompt.
    var compact = ""
    /// What stands before the first message of a new conversation, for a program that takes one as it starts and stays
    /// open: "--", or an option that ends in "=", which has the message in the same word. Either keeps a message that
    /// begins with a dash from being read as an option. Empty when it takes none, and for OpenClaw, whose
    /// page has no field: the --message of its help was not seen to work. Each was tried with Tests/FirstMessage/first.sh.
    var first = ""
    /// Whether `omlx-cli launch` sets it up. One that oMLX has no integration for is started with the app's own
    /// recipe on oMLX too, through the app's helper, as on every other engine (see `EngineRun`).
    var integrated = true

    /// The one the launcher began with, and what a project uses until another is chosen for it.
    static let standard = "claude"
    /// Programs with a window of their own. oMLX sets them up too, but they are not a chat in a folder.
    static let apps: Set<String> = ["claude_desktop", "codex_app", "dsh"]
    /// Its package in the npm registry for the version that is installed: OpenCode 2 is one of its own, `@opencode/cli`, and
    /// `opencode-ai` stays at version 1.
    func package(for installed: String?) -> String {
        guard id == "opencode", let installed, HarnessVersion.plain(installed), !HarnessVersion.newer("2.0", than: installed) else { return package }
        return "@opencode/cli"
    }
    /// The ones oMLX starts in a terminal, in its own order, then those the app starts itself on every engine.
    static let known: [Harness] = [
        Harness(id: "claude", name: "Claude Code", continues: ["--continue"], resumes: ["--resume"], opens: ["--resume"],
                minimum: Catalog.minimum, install: "npm install -g @anthropic-ai/claude-code",
                update: ["claude", "update"], package: "@anthropic-ai/claude-code", compact: "/compact", first: "--"),
        // Its /compact is `SlashCommand::Compact` in codex-rs/tui/src/slash_command.rs: "summarize conversation to
        // prevent hitting the context limit".
        Harness(id: "codex", name: "Codex", continues: ["resume", "--last"], resumes: ["resume"], opens: ["resume"],
                install: "npm install -g @openai/codex", update: ["codex", "update"], package: "@openai/codex", compact: "/compact", first: "--"),
        // It has no list to open from the command line. One conversation is opened by its id. Its /compact is the slash
        // name of the command `session.compact`, "Compact session", in packages/tui/src/routes/session/index.tsx.
        Harness(id: "opencode", name: "OpenCode", continues: ["--continue"], opens: ["--session"],
                install: "curl -fsSL https://opencode.ai/install | bash", update: ["opencode", "upgrade"], package: "opencode-ai",
                compact: "/compact", first: "--prompt="),
        Harness(id: "openclaw", name: "OpenClaw", install: "npm install -g openclaw",
                update: ["openclaw", "update"], package: "openclaw"),
        // Its --resume takes a session's id or title and shows no list, and changes into the folder the session was
        // recorded in. The list is `hermes sessions`, another command than the `hermes chat` that oMLX starts. Its
        // --continue takes the newest session of the folder's git repository, which may be another folder's.
        Harness(id: "hermes", name: "Hermes Agent", continues: ["--continue"], opens: ["--resume"], minimum: 64 * 1024,
                install: "curl -fsSL https://raw.githubusercontent.com/NousResearch/hermes-agent/main/scripts/install.sh | bash",
                update: ["hermes", "update"], first: "--query="),
        // Without a target, `pi update` updates Pi itself and none of its extensions. Its /compact is a built-in
        // command, "Manually compact the session context", in dist/core/slash-commands.js (Pi 1.10). Its --continue
        // takes the folder's newest session, its --resume shows a list of the folder's sessions, and --session opens
        // one by its id (dist/cli/args.js).
        Harness(id: "pi", name: "Pi", continues: ["--continue"], resumes: ["--resume"], opens: ["--session"],
                install: "npm install -g @earendil-works/pi-coding-agent", update: ["pi", "update"],
                package: "@earendil-works/pi-coding-agent", compact: "/compact", first: "--"),
        // Its --resume without an id shows the sessions of every folder, and with one opens that session in the folder
        // it was recorded in (vibe/cli-rust/src/cli.rs, Mistral Vibe 3.2).
        Harness(id: "vibe", name: "Mistral Vibe", continues: ["--continue"], resumes: ["--resume"], opens: ["--resume"],
                install: "uv tool install mistral-vibe", update: ["vibe", "update"], first: "--"),
        // Its --resume takes an optional id, which its own documentation writes in one word with the option. Its
        // --continue picks a session by repository and branch first, so it may be another folder's.
        Harness(id: "copilot", name: "Copilot CLI", continues: ["--continue"], resumes: ["--resume"], opens: ["--resume="],
                install: "npm install -g @github/copilot", update: ["copilot", "update"], package: "@github/copilot", first: "--interactive="),
        // Not oMLX's: the app starts these itself, on oMLX as well. Qwen Code's --resume without an id shows its picker,
        // and its /compress, "Compresses the context by replacing it with a summary", is its /compact (Qwen Code 0.30).
        // With an id, --resume opens only a session of the folder it is started in, which is the chat's.
        Harness(id: "qwen", name: "Qwen Code", continues: ["--continue"], resumes: ["--resume"], opens: ["--resume"],
                install: "npm install -g @qwen-code/qwen-code", update: ["qwen", "update"], package: "@qwen-code/qwen-code",
                compact: "/compress", first: "--prompt-interactive=", integrated: false),
        // `omp update` updates the program, however it was installed; npm has its package too. Its /compact is a built-in
        // command, "Manually compact the session context", in src/slash-commands/builtin-lifecycle.ts (Oh My Pi 19.6).
        // Its --resume shows the folder's sessions, and with an id opens that one (src/cli/flag-tables.ts, 19.7).
        Harness(id: "omp", name: "Oh My Pi", continues: ["--continue"], resumes: ["--resume"], opens: ["--resume"],
                install: "curl -fsSL https://omp.sh/install | sh", update: ["omp", "update"], package: "@oh-my-pi/pi-coding-agent",
                compact: "/compact", first: "--", integrated: false),
        // Its --resume without a name goes on with the newest session of any folder, and it has no list to open, so it
        // gets neither. With --session-id it opens that one session (crates/goose-cli/src/cli.rs, Goose 1.64). It is not
        // on npm. Its /compact, "Compact the current conversation to reduce context length while preserving key
        // information", asks to confirm, and Return says yes (Goose 1.63).
        Harness(id: "goose", name: "Goose", opens: ["--resume", "--session-id"],
                install: "curl -fsSL https://github.com/aaif-goose/goose/releases/download/stable/download_cli.sh | CONFIGURE=false bash",
                update: ["goose", "update"], compact: "/compact", first: "--text=", integrated: false),
    ]

    /// A name oMLX could take: lower-case letters, digits and underscores, and not one of the apps.
    static func valid(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first, id.count <= 40, ("a" ... "z").contains(first) else { return false }
        return !apps.contains(id) && id.unicodeScalars.allSatisfy {
            ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "_"
        }
    }
    /// What is known about one. A name the launcher has not heard of is started as oMLX starts it,
    /// and can only begin a new conversation.
    static func named(_ id: String) -> Harness {
        known.first { $0.id == id } ?? Harness(id: id, name: id)
    }
    /// Whether the launcher can read which conversations it has had in a folder, from the harness's own
    /// records (see `Histories`). OpenClaw keeps its sessions per agent and not per folder, so it has none here.
    var keepsTranscripts: Bool { Histories.readable.contains(id) }
    /// Whether the launcher can tell which conversation a running one is, so that the line under
    /// its chat can show that conversation's figures and a chat can be gone on with after a quit.
    /// Claude Code lists its running sessions, Codex holds its conversation's file open, and with
    /// OpenCode it is the conversation that changes in the folder while the chat runs.
    var reportsSession: Bool { Histories.identified.contains(id) }
    /// A shorter name where a row has little room, as in the sidebar. The full one is in its tooltip.
    var short: String { Harness.shortNames[id] ?? name }
    private static let shortNames = ["claude": "Claude", "hermes": "Hermes", "vibe": "Vibe", "copilot": "Copilot", "qwen": "Qwen"]
    /// Claude Code names the model tiers that every model has to fit beside.
    var tiered: Bool { id == Harness.standard }
    /// Whether this could be its name for a conversation. Nothing else is ever handed to it as one.
    func names(session: String) -> Bool {
        switch id {
        case "opencode": OpenCodeStore.names(session)
        case "hermes": HermesStore.names(session)
        case "goose": GooseStore.names(session)
        default: UUID(uuidString: session) != nil
        }
    }
    /// Whether a chat can ask for the list of its earlier conversations: its own list, or the launcher's.
    var lists: Bool { !resumes.isEmpty || (keepsTranscripts && !opens.isEmpty) }
    /// Whether its own way to continue takes the newest conversation of the folder it starts in. Hermes Agent's takes
    /// the newest of the folder's git repository, and Copilot CLI's the best match of repository and branch, so either
    /// may go on with another folder's. Continue then opens the folder's newest one by its id (see `PickerState.lastChat`).
    var continuesHere: Bool { !["hermes", "copilot"].contains(id) }
    /// Whether Continue runs its own way to continue, which takes the folder's newest conversation.
    var continuesItself: Bool { continuesHere && !continues.isEmpty }
    /// Whether Continue goes on with the folder's newest conversation by its id instead, as the launcher reads it from
    /// the harness's records: its own way could take another folder's, or it has none. Its own is never run then.
    var continuesByID: Bool { !continuesItself && keepsTranscripts && !opens.isEmpty }

    /// What follows `--` when oMLX starts it: nothing for a new conversation, nil when it has no such way.
    /// One conversation is asked for by its id, and only by something that can be one.
    func arguments(_ mode: ChatMode, session: String? = nil) -> [String]? {
        switch mode {
        case .new: return session == nil ? [] : nil
        // An update is the program's own command, not a way to start a conversation through oMLX.
        case .update: return nil
        case .continue: return session == nil && !continues.isEmpty ? continues : nil
        case .resume:
            guard let session else { return resumes.isEmpty ? nil : resumes }
            guard let last = opens.last, names(session: session) else { return nil }
            return last.hasSuffix("=") ? opens.dropLast() + [last + session] : opens + [session]
        }
    }

    /// Reads what `omlx-cli launch list` prints: a name, what oMLX calls it, and whether it found it.
    /// Whatever else is in the text, such as what a shell says when it starts, is passed over.
    static func parse(_ text: String) -> [Harness] {
        var result: [Harness] = [], seen = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            let state: Bool, rest: Substring
            var why = ""
            if line.hasSuffix(" (installed)") { state = true; rest = line.dropLast(12) }
            else if line.hasSuffix(" (not installed)") { state = false; rest = line.dropLast(16) }
            // The app's helper, for an engine other than oMLX, names a harness it cannot start and says why.
            else if line.hasSuffix(")"), let cut = line.range(of: " (unavailable: ") {
                why = String(line[cut.upperBound...].dropLast()).trimmingCharacters(in: .whitespaces)
                guard !why.isEmpty, printable(why), why.count <= 300 else { continue }
                state = true
                rest = line[..<cut.lowerBound]
            }
            else { continue }
            guard line.first == " " else { continue }
            let words = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard words.count == 2 else { continue }
            let id = String(words[0]), title = words[1].trimmingCharacters(in: .whitespaces)
            guard valid(id), printable(title), !title.isEmpty, title.count <= 60, seen.insert(id).inserted else { continue }
            // What it is called is oMLX's to say. What it can be asked for is the launcher's own knowledge.
            var harness = named(id)
            harness.name = title
            harness.installed = state
            harness.unavailable = why
            result.append(harness)
        }
        return result
    }

    /// Asks oMLX which ones it finds. `command` is the whole command line, shell included: what is
    /// installed depends on the `PATH`, and a chat gets its `PATH` from the account's shell.
    /// Nil when oMLX's tool cannot be run or says nothing that can be read.
    ///
    /// What is printed goes to a file and not through a pipe: a shell's own files may leave a program
    /// behind that keeps a pipe open, and then the end of the output would never come.
    @concurrent static func list(_ command: [String], environment: [String: String],
                                 patience: Duration = .seconds(10)) async -> [Harness]? {
        guard let data = await output(of: command, environment: environment, patience: patience) else { return nil }
        // The list is a few hundred bytes. Whatever a shell's own files print before it is not read past this.
        let found = parse(String(decoding: data.prefix(256 * 1024), as: UTF8.self))
        return found.isEmpty ? nil : found
    }
    /// Asks a harness's own program which version it is. `command` is the whole command line, shell
    /// included, for the same reason: the program is found on the `PATH` of the account's shell.
    @concurrent static func version(_ command: [String], environment: [String: String],
                                    patience: Duration = .seconds(10)) async -> String? {
        // Only what the program prints as its answer is read, not what it or the shell complains about:
        // a warning can carry a version number of something else.
        guard let data = await output(of: command, environment: environment, patience: patience) else { return nil }
        // A shell may print a line or two of its own first. The version is looked for in each line.
        let text = String(decoding: data.prefix(16 * 1024), as: UTF8.self)
        for line in text.split(whereSeparator: \.isNewline).prefix(40) {
            if let version = HarnessVersion.read(String(line)) { return version }
        }
        return nil
    }
    /// What a command prints, once it has ended. Nil when it cannot be run.
    @concurrent private static func output(of command: [String], environment: [String: String], patience: Duration) async -> Data? {
        guard let executable = command.first, executable.hasPrefix("/"), fm.isExecutableFile(atPath: executable) else { return nil }
        let file = fm.temporaryDirectory.appendingPathComponent("Shellstar-harnesses-\(UUID().uuidString)")
        guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let output = FileHandle(forWritingAtPath: file.path) else { return nil }
        defer {
            try? output.close()
            try? fm.removeItem(at: file)
        }
        let process = Process(), words = FileMask.handing(command)
        process.executableURL = URL(fileURLWithPath: words[0])
        process.arguments = Array(words.dropFirst())
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: environment["HOME"].flatMap { folder($0) ? $0 : nil } ?? "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let started: Bool = await withCheckedContinuation { done in
            process.terminationHandler = { _ in done.resume(returning: true) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                done.resume(returning: false)
                return
            }
            // A shell that waits for something it will never get is not waited for. An interactive
            // shell does not listen to a polite request to end, so this is not one.
            let pid = process.processIdentifier
            Task.detached {
                try? await Task.sleep(for: patience)
                if process.isRunning { kill(pid, SIGKILL) }
            }
        }
        guard started, let data = try? Data(contentsOf: file) else { return nil }
        return data
    }
}
