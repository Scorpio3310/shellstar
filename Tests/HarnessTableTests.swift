import AppKit
import Foundation

/// Every table, switch and list of the app that names harnesses, walked for all of `Harness.known`, on every engine, in
/// the Chat view and in the terminal. Each harness has an entry or a reason here why it has none, and the entries agree
/// with each other, with the launcher script and with the documents. SHELLSTAR_TEST_ONLY=tables runs these alone.
///
/// What fails says it in one line: the harness, the table, the file. So does a new harness that was left out of a table,
/// and a new file of Sources that names three harnesses and is walked nowhere here (`tablesNobodyWalks`).
extension Tests {
    /// Gaps that were found and are not mended yet. Each is printed as KNOWN and fails nothing, but a mark whose gap is
    /// gone fails, so that it is taken out with the fix.
    nonisolated static let harnessGaps: [HarnessGap] = []

    static func harnessTables(_ temp: URL) throws {
        let root = temp.appendingPathComponent("harness-tables")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var walk = HarnessWalk()
        tablesOfHarnesses(&walk)
        tablesOfRecords(&walk)
        try tablesOfTheChatView(&walk, root)
        try tablesOfWiring(&walk, root)
        try tablesOfEngines(&walk, root)
        try tablesOfTheBenchmark(&walk, root)
        try tablesOfTheScript(&walk, root)
        tablesOfTheDocuments(&walk, root)
        tablesNobodyWalks(&walk)
        walk.finish(harnessGaps)
        harnessWalkItself()
    }

    // MARK: What each harness is

    /// A conversation's id as each harness writes them, for the harnesses that open one by it.
    nonisolated private static let ids = [
        "claude": uuid, "codex": uuid, "pi": uuid, "vibe": uuid, "copilot": uuid, "qwen": uuid, "omp": uuid,
        "opencode": "ses_0123456789abcdef", "hermes": "20261216_093015_a1b2c3", "goose": "20261216_1",
    ]
    nonisolated private static let uuid = "11111111-1111-4111-8111-111111111111"

    private static func tablesOfHarnesses(_ walk: inout HarnessWalk) {
        let file = "Sources/Harness.swift", all = Harness.known
        walk.table("Names", file) { id in
            let harness = Harness.named(id)
            return Harness.valid(id) && !harness.name.isEmpty && !harness.short.isEmpty && harness.name != id
                && all.filter { $0.id == id || $0.name == harness.name || $0.short == harness.short }.count == 1
        }
        walk.table("Install command", file) { !Harness.named($0).install.isEmpty }
        walk.table("Update command", file) { Harness.named($0).update.first == $0 }
        walk.table("Continue", file, none: ["openclaw": "it goes on with its own main session, whatever the folder",
                                            "goose": "its --resume takes the newest session of any folder"]) { !Harness.named($0).continues.isEmpty }
        walk.table("The harness's own list of chats", file,
                   none: ["opencode": "no list from the command line", "openclaw": "no list", "goose": "no list",
                          "hermes": "its list is another command than the one oMLX starts"]) { !Harness.named($0).resumes.isEmpty }
        walk.table("A first message for a chat in the terminal", file, none: ["openclaw": "its page has no field to write it in"]) { !Harness.named($0).first.isEmpty }
        walk.table("Opening one chat by its id", file, none: ["openclaw": "its sessions say no folder"]) { !Harness.named($0).opens.isEmpty }
        walk.table("Conversation ids", file, none: ["openclaw": "no chat of its is opened by an id"], names: ids.keys) { id in
            guard let session = ids[id], let words = Harness.named(id).arguments(.resume, session: session) else { return false }
            return words.last?.hasSuffix(session) == true
        }
        walk.table("Package at npm", file, none: ["hermes": "not on npm", "vibe": "not on npm", "goose": "not on npm"]) {
            !Harness.named($0).package.isEmpty
        }
        walk.table("Compact command", file, none: ["openclaw": "not known for certain", "hermes": "not known for certain",
                                                   "vibe": "not known for certain", "copilot": "not known for certain"]) {
            Harness.named($0).compact.hasPrefix("/")
        }
        let own = Set(all.map(\.id).filter { LaunchOptions.own($0).switches.count + LaunchOptions.own($0).valued.count > 0 })
        walk.same("Example of Launch Options", "Sources/LaunchOptionsView.swift",
                  Set(all.filter { LaunchOptionsSheet.example($0).hasPrefix("--") }.map(\.id)), own, "`LaunchOptions.own`")
    }

    // MARK: The records of earlier chats

    private static func tablesOfRecords(_ walk: inout HarnessWalk) {
        let acp = AcpHarness.harnesses, chat = ChatSurface.harnesses
        walk.table("Recent Chats", "Sources/Histories.swift", none: ["openclaw": "its sessions say no folder"], names: Histories.readable) {
            Histories.readable.contains($0)
        }
        // The readers read the person's own records, so what each switch names is read from the source.
        walk.cases("Recent Chats' readers", "Sources/Histories.swift", from: "static func list(_ tool", to: "default:",
                   Histories.readable, "`Histories.readable`")
        walk.cases("Which conversation runs", "Sources/PickerState.swift", from: "var identify:", to: "default:",
                   Histories.found, "`Histories.found`")
        walk.cases("Figures of the newest reply", "Sources/PickerState.swift", from: "var figures:", to: "default:",
                   Histories.identified.subtracting([Harness.standard]), "`Histories.identified` without Claude Code")
        walk.table("The Chat view's records of an ACP agent", "Sources/AcpHistory.swift", of: acp, names: AcpHistory.harnesses) {
            AcpHistory.harnesses.contains($0)
        }
        walk.cases("The Chat view's readers of an ACP agent", "Sources/AcpHistory.swift", from: "let events: [ChatEvent]? = switch harness",
                   to: "default:", AcpHistory.harnesses, "`AcpHistory.harnesses`")
        walk.cases("The Chat view's records", "Sources/ChatHistory.swift", from: "static func read(harness", to: "default:",
                   chat.subtracting(acp), "`ChatSurface.harnesses` without the ACP agents")
        walk.cases("Whether a chat's conversation is still there", "Sources/Store.swift", from: "static func of(_ record: ViewChat",
                   to: "default:", chat, "`ChatSurface.harnesses`")
        // Search Inside Chats reads the same records for its index: a harness has them in files, or in a database of its own.
        let databases: Set = ["codex", "opencode", "hermes", "goose"], kept = "Sources/ChatIndexRecords.swift"
        let files = Histories.readable.subtracting(databases), rest = "`Histories.readable` without those that keep a database"
        walk.cases("Search Inside Chats' files", kept, from: "private static func list(", to: "default:", files, rest)
        walk.cases("Search Inside Chats' titles", kept, from: "private static func said(", to: "default:", files, rest)
        walk.cases("Search Inside Chats' databases", kept, from: "private static func rows(", to: "default:", databases, "the harnesses that keep a database")
        // Codex keeps the list in its database, and a conversation in a file.
        walk.cases("Whether a chat that was found is still there", kept, from: "static func look(", to: "default:", files.union(["codex"]), rest + ", and Codex")
        walk.cases("Who else writes a conversation", "Sources/ChatWriters.swift", from: "static func outside(", to: "default:",
                   chat.subtracting(acp), "`ChatSurface.harnesses` without the ACP agents")
        walk.table("The programs of an ACP agent", "Sources/ChatWriters.swift", of: acp) { ChatWriters.acpProgram($0) }
        // The page Agents of a chat: what each agent did, from its harness's records, and what the chat is told of it while it works.
        let paged = AgentRecords.harnesses, report = "no page of its agents yet: a click on one opens its report in the chat"
        walk.table("An agent's record", "Sources/AgentRecords.swift", of: chat,
                   none: ["pi": "it has no agents of its own", "qwen": report, "omp": report, "goose": report, "hermes": report], names: paged) { paged.contains($0) }
        walk.cases("Finding an agent's record", "Sources/AgentRecords.swift", from: "switch key.harness", to: "default:", paged, "`AgentRecords.harnesses`")
        let written = "it writes its agents' steps down, and the record is read as it grows", ended = "it hands over what a command printed once that has ended"
        walk.table("An agent's steps, told as it works", "Sources/AgentWork.swift", of: paged, none: ["vibe": written, "opencode": written], names: AgentWork.tells) {
            AgentWork.tells.contains($0)
        }
        walk.table("What an agent's command prints, while it runs", "Sources/AgentWork.swift", of: paged, none: ["claude": ended, "vibe": ended], names: AgentPageWords.prints) {
            AgentPageWords.prints.contains($0)
        }
    }

    // MARK: The Chat view

    private static func chatWords(_ id: String) -> [String] {
        let start = ChatStart(folder: "/", model: "M", permission: .ask)
        return switch id {
        case "claude": ClaudeStreamEngine.words(start)
        case "codex": CodexAppServerEngine.words
        case "pi": PiRpcEngine.words(start, extensionFile: "/pi-chat.js")
        default: AcpHarness.words(id)
        }
    }
    /// The modes a chat of the harness offers in the composer, as the app knows them.
    private static func chatModes(_ id: String) -> [ChatPermissionMode] {
        let own = ChatSessionController.modes(id)
        return own.isEmpty ? ChatPermissionMode.modes(id) : own.map(ChatPermissionMode.init)
    }

    private static func tablesOfTheChatView(_ walk: inout HarnessWalk, _ root: URL) throws {
        walk.table("What its system prompt and tools usually take", "Sources/ContextWeight.swift", of: Set(ChatSurface.harnesses), names: ContextBase.usual.keys) { (ContextBase.usual[$0] ?? 0) > 0 }
        let chat = ChatSurface.harnesses, acp = AcpHarness.harnesses
        // What each harness needs beside the project when a chat is kept to its folder, and why two can't be.
        let gateways = ["openclaw": "its tools run in a gateway outside the chat", "hermes": "its tools run in a gateway outside the chat"]
        walk.table("Keep to This Folder", "Sources/Fence.swift", none: gateways, names: Fence.harnesses.keys) { id in
            guard let needs = Fence.harnesses[id] else { return false }
            return !(needs.read + needs.write + needs.folders).isEmpty
        }
        walk.same("Keep to This Folder's gateways", "Sources/Fence.swift", Fence.gateway, Set(gateways.keys), "the harnesses without an entry")
        walk.table("Chat view", "Sources/ChatSurface.swift", none: ["openclaw": "no stream of events that the app could drive"], names: chat) {
            ChatSurface.offered($0)
        }
        walk.table("The version it was checked with", "Sources/HarnessChecked.swift", names: HarnessChecked.versions.keys) { HarnessChecked.versions[$0] != nil }
        walk.table("Beginning in the Chat view", "Sources/ChatOptions.swift", of: chat) { ChatSurface.begins($0) }
        walk.table("Words for the Chat view", "Sources/AcpHarness.swift", of: chat) { !chatWords($0).isEmpty }
        walk.cases("The Chat view's engines", "Sources/PickerState+ChatMode.swift", from: "private func chatEngine(", to: "default:",
                   chat.subtracting(acp), "`ChatSurface.harnesses` without the ACP agents")
        walk.cases("What it can do in the Chat view", "Sources/ChatOptions.swift", from: "static func standard(_ harness: String) -> ChatCapabilities",
                   to: "extension ChatPermissionMode", Set(walk.ids), "`Harness.known`")
        walk.same("Edit and resend", "Sources/ChatRewind.swift", Set(walk.ids.filter { !ChatRewinding.standard($0).isEmpty }),
                  Set(walk.ids.filter { ChatCapabilities.standard($0).rewind }), "`ChatCapabilities.rewind`")

        // To these a picture goes as its path while nobody knows whether the model sees: they would leave it out without a
        // word, or, as Hermes Agent, may show it to another service's model.
        walk.table("Pictures only for a model known to see", "Sources/ChatAttachment.swift", of: chat,
                   none: ["claude": "it sends a picture to any model",
                          "goose": "it knows from a list of its own which models see, so its pictures always go as their paths"],
                   names: ChatSessionController.seesWhenTold) { ChatSessionController.seesWhenTold.contains($0) }

        let words: Set = ["claude", "codex"]  // The app's own words for their modes, in `ChatPermissionMode.modes`.
        walk.table("Modes", "Sources/AcpHarness.swift", of: chat) { words.contains($0) || !ChatSessionController.modes($0).isEmpty }
        for id in walk.ids where chat.contains(id) {
            let modes = chatModes(id), titles = modes.map(\.title), harness = ChatSessionController.modes(id)
            func mode(_ good: Bool, _ what: String) { walk.expect(good, id, "Modes", "Sources/AcpHarness.swift", what) }
            mode(ChatCapabilities.standard(id).modes, "`ChatCapabilities` says that it has no modes")
            mode(Set(titles).count == titles.count && Set(modes.map(\.permission)).count == modes.count, "two modes have one name or one id")
            mode(modes.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil }, "a mode has no symbol")
            mode(modes.allSatisfy { $0.note?.isEmpty == false }, "a mode does not say what it does")
            let standard = ChatSessionController.standard(id)
            mode(modes.contains { $0.permission == standard } || harness.contains { $0.nearest == standard }, "the mode a chat begins in is not offered")
            // The mode that never asks says so, and no other mode does.
            for each in modes {
                let bypasses = each.permission == .bypass || harness.contains { $0.permission == each.permission && $0.nearest == .bypass }
                let says = each.note?.lowercased().contains("never asks") == true
                mode(bypasses == says, "\(each.title) " + (bypasses ? "never asks, and does not say so" : "says that it never asks"))
            }
        }
        // A move to the terminal keeps the mode. One mode at most is the terminal's own default, and needs no words.
        walk.table("The mode in the terminal", "Sources/AcpHarness.swift", of: chat,
                   none: ["pi": "its terminal has no modes", "omp": "no option for it: it starts in its default",
                          "goose": "no option for it: it starts in its default", "hermes": "no option for it: it starts in its default"]) { id in
            let modes = chatModes(id), silent = modes.filter { ChatSurface.terminalWords(id, permission: $0.permission, effort: nil).isEmpty }
            return !modes.isEmpty && silent.count < modes.count && silent.count <= 1
        }
        // What each agent calls the engine's model by, and the name the model has in the app.
        let models = ["copilot": "shellstar/M", "omp": "shellstar/M", "opencode": "omlx/M", "hermes": "custom:omlx:M", "goose": "M",
                      "vibe": "shellstar-0123", "qwen": "$runtime|openai|M(openai)"]
        walk.table("The model as its agent names it", "Sources/AcpHarness.swift", of: acp, names: models.keys) { id in
            models[id].flatMap { AcpHarness.engineModel($0, name: "M", harness: id, current: "M") } == "M"
        }
        // The harnesses whose agents list an /init in what was recorded of them.
        for id in walk.ids where chat.contains(id) {
            let listed = walk.text("Tests/Fixtures/acp/\(id).jsonl").contains(#""name":"init""#) || words.contains(id)
            guard listed, let said = ChatCommand.own("init", harness: id) else { continue }
            walk.expect(said.contains("CLAUDE.md") == (id == Harness.standard), id, "Words for /init", "Sources/ChatCommand.swift",
                        "the / menu says “\(said)”")
        }
        walk.note("Words for /init", "Sources/ChatCommand.swift")

        // The question about the folder, and the files it is asked for.
        let asked = ChatFolderTrust.asked
        walk.table("Trust this folder?", "Sources/ChatFolderTrust.swift", of: chat,
                   none: ["pi": "it keeps its own check, and loads nothing of an untrusted folder",
                          "vibe": "it keeps its own check, and loads nothing of an untrusted folder",
                          "goose": "it loads nothing that runs from a folder", "hermes": "it loads nothing that runs from a folder"],
                   names: asked.union(ChatFolderTrust.askOwn)) { asked.contains($0) }
        let project = root.appendingPathComponent("trust")
        for path in [".claude/settings.json", ".codex/config.toml", ".github/hooks/a.json", ".opencode/plugin/a.js", ".omp/config.yml", ".qwen/settings.json"] {
            let url = project.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: url)
        }
        walk.same("The files a folder is asked about for", "Sources/ChatFolderTrust.swift",
                  Set(walk.ids.filter { !ChatFolderTrust.found($0, folder: project.path, top: nil, from: project.path).isEmpty }),
                  asked, "`ChatFolderTrust.asked`")
        // Whether that yes counts in the worktree of a task of Run Later, which nobody is asked about at night.
        let later = "Sources/RunLaterTrust.swift"
        walk.table("What else is compared in a task's worktree", later, of: asked,
                   none: ["omp": "its extensions, hooks, tools and plugins are among the files it is asked about for"]) { !LaterTrust.also($0).isEmpty }
        walk.cases("Trusted by the harness's own record", later, from: "static func covers(", to: "default:",
                   asked.subtracting(["opencode", "omp"]), "the harnesses that keep a record of trusted folders; for the others there is the app's")
    }

    // MARK: What a chat is given as it starts

    /// What a chat of the harness is told of the browser, beside the variables that every chat has. Hermes Agent's has a
    /// pass of its own.
    private static func toldOfTheBrowser(_ id: String, _ root: URL, unasked: Bool = false) -> [String: String] {
        let files = root.appendingPathComponent("browser").path
        var setup = BrowserWiring.Setup(helper: "/opt/shellstar-browser", socket: "/tmp/b.sock", resources: fm.currentDirectoryPath, files: files)
        setup.unasked = unasked
        let pass = id == HermesBrowser.tool ? HermesBrowser.pass(in: files) : nil
        defer { if let pass { HermesBrowser.discard(pass) } }
        return BrowserWiring.environment(tool: id, setup: setup, base: [:], hermes: pass)
            .filter { ![BrowserWire.socketVariable, BrowserWire.helperVariable].contains($0.key) }
    }

    private static func tablesOfWiring(_ walk: inout HarnessWalk, _ root: URL) throws {
        // The hooks.
        let hooks = HookWiring.Setup(helper: "/opt/shellstar-hook", socket: "/tmp/h.sock", files: root.appendingPathComponent("hooks").path)
        let hooked = HookWiring.harnesses
        walk.table("Hooks", "Sources/HookWiring.swift", none: ["openclaw": "no hooks for one run", "hermes": "no hooks for one run",
                                                               "goose": "its plugins' hooks come only from its own folders", "vibe": "it has none"],
                   names: hooked.union(HookWiring.asking)) { hooked.contains($0) }
        let given = Dictionary(uniqueKeysWithValues: walk.ids.map { ($0, HookWiring.environment(tool: $0, setup: hooks, base: [:])) })
        walk.same("The hooks' socket and helper", "Sources/HookWiring.swift", Set(given.filter { !$0.value.isEmpty }.keys),
                  hooked.union(HookWiring.asking), "`HookWiring.harnesses` and `asking`")
        walk.table("The hooks' words", "Sources/HookWiring.swift", of: hooked, none: ["qwen": "its recipe writes them in the run's settings"]) {
            given[$0]?[HookWire.wordsVariable] != nil || given[$0]?[BrowserWiring.opencodeVariable] != nil
        }
        walk.cases("Reading the hooks' reports", "Sources/HookProtocol.swift", from: "var report: HookReport? = switch harness", to: "default:",
                   hooked, "`HookWiring.harnesses`")
        walk.cases("Tool calls in fingerprints", "Sources/HookProtocol.swift", from: "static func step(harness", to: "default:",
                   hooked, "`HookWiring.harnesses`")

        // The browser for agents.
        let quietly = Dictionary(uniqueKeysWithValues: walk.ids.map { ($0, toldOfTheBrowser($0, root)) })
        let browsing = Set(quietly.filter { !$0.value.isEmpty }.keys)
        walk.table("The browser for agents", "Sources/BrowserWiring.swift", none: ["openclaw": "its agent runs in a gateway of its own, with the servers of its own settings"]) {
            browsing.contains($0)
        }
        walk.same("The browser with a session", "Sources/BrowserWiring.swift", BrowserWiring.sessions.subtracting(ChatSurface.harnesses), [], "`ChatSurface.harnesses`")
        walk.same("The browser's empty pane", "Sources/BrowserPane.swift",
                  Set(walk.ids.filter { !BrowserPane.emptyLine(Harness.named($0), hermesSkill: true).contains("cannot use the browser") }),
                  browsing, "`BrowserWiring.environment`")
        let unasked = Set(browsing.filter { id in id != HermesBrowser.tool && toldOfTheBrowser(id, root, unasked: true) != quietly[id] })
        // OpenCode asks only where the person's own rules say so, so Settings leaves it out.
        walk.same("Use Browser Tools Without Asking", "Sources/BrowserPolicy.swift", named(BrowserSettings.askingHarnesses.joined(separator: ", ")),
                  unasked.subtracting(["opencode"]).union(BrowserWiring.answered), "`BrowserWiring.environment` with `unasked`, and `answered`")

        // The network.
        walk.table("Quiet", "Sources/NetworkQuiet.swift", names: Set(NetworkQuiet.values.keys).union(NetworkQuiet.words.keys)) {
            NetworkQuiet.values[$0]?.isEmpty == false || NetworkQuiet.words[$0]?.isEmpty == false
        }
        let still = "nothing is known that Quiet leaves on"
        walk.table("What Quiet leaves on", "Sources/NetworkQuiet.swift", none: ["openclaw": still, "pi": still, "vibe": still, "copilot": still],
                   names: NetworkQuiet.gaps.keys) { NetworkQuiet.gaps[$0]?.hasPrefix(Harness.named($0).name) == true }
        walk.table("What its hosts are for", "Sources/NetworkCause.swift", names: NetCauses.hosts.keys) { NetCauses.hosts[$0]?.isEmpty == false }
        for id in walk.ids {
            for text in [NetworkHub.blockGaps[id], NetworkHub.gap(of: id)].compactMap({ $0 }) {
                walk.expect(text.hasPrefix(Harness.named(id).name), id, "What Block Internet leaves out", "Sources/NetworkBlock.swift", "names another harness")
            }
        }
        walk.note("What Block Internet leaves out", "Sources/NetworkBlock.swift")

        // The project's instructions.
        let list = ProjectInstructions.harnesses, personal = ProjectInstructions.personalHarnesses, source = "Sources/ProjectInstructions.swift"
        walk.table("Read By", source, names: list) { id in list.filter { $0 == id }.count == 1 }
        var project = InstructionFiles(folder: "/")
        project.agents = "/AGENTS.md"
        project.anyAgents = true
        walk.table("What it makes of AGENTS.md", source, none: ["openclaw": "it reads its own workspace only"]) {
            [.reads, .bridged].contains(ProjectInstructions.reading($0, project).state)
        }
        project.override = "/AGENTS.override.md"
        walk.sentence("AGENTS.override.md", "Sources/InstructionsView.swift", from: #"+ " is what "#, to: "read in place of AGENTS.md",
                      Set(walk.ids.filter { ProjectInstructions.reading($0, project).state == .misses }), "`ProjectInstructions.reading`")
        let takes = "it takes no instructions as it starts"
        walk.table("Just for Me", source, none: ["vibe": takes, "openclaw": takes], names: personal) { personal.contains($0) }
        let wired = Dictionary(uniqueKeysWithValues: walk.ids.map {
            ($0, InstructionWiring.plan(tool: $0, files: InstructionFiles(folder: "/"), readsClaude: false, personal: "Mine",
                                        personalFile: "/own/mine.md", base: [:]))
        })
        walk.same("Just for Me's words", source, Set(wired.filter { $0.value != InstructionWiring.Plan() }.keys), personal,
                  "`ProjectInstructions.personalHarnesses`")

        // `goose acp` and its like are commands of their own, which would end at a word for the terminal.
        // The browser's are left out of a chat whose session gets the browser itself (see `BrowserWiring.session`).
        for id in walk.ids where chatWords(id).first == "acp" {
            let browser = BrowserWiring.sessions.contains(id) ? nil : quietly[id]?[BrowserWire.wordsVariable]
            let words = [given[id]?[HookWire.wordsVariable], browser, NetworkQuiet.words[id]?.first].compactMap { $0 }
            walk.expect(words.isEmpty, id, "Words for the Chat view", "Sources/AcpHarness.swift", "`\(id) acp` is given its terminal's words: \(words)")
        }

        walk.table("Interrupt", "Sources/Stuck.swift", none: ["hermes": "only Control-C stops a turn, and can end it",
                                                              "goose": "only Control-C stops a turn, and can end it"]) { StuckKeys.escapes($0) != nil }
        for id in walk.ids where StuckKeys.answers(id) {
            walk.expect(StuckKeys.escapes(id) != nil, id, "Interrupt and Ask Why", "Sources/Stuck.swift", "is asked after a key that it does not have")
        }
        walk.note("Interrupt and Ask Why", "Sources/Stuck.swift")
        let measured = "its first request was not measured"
        walk.table("The context it needs to start", "Sources/ContextGuard.swift", none: ["copilot": measured, "hermes": measured, "openclaw": measured],
                   names: HarnessStart.characters.keys) { HarnessStart.needs($0) != nil }
    }

    // MARK: Every engine, in the Chat view and in the terminal

    private static func tablesOfEngines(_ walk: inout HarnessWalk, _ root: URL) throws {
        let model = "Model-7B", key = "sk-of-the-tables", base = "http://127.0.0.1:9911", file = "Sources/EngineRecipes.swift"
        let files = "set up only in its own settings files", oMLX = "oMLX's launcher starts it"
        func engine(_ kind: EngineKind, key: String = "", wires: Recipe.Wires = .all) -> FakeEngine {
            FakeEngine(kind: kind, answer: { _ in Catalog(state: .ready) }, target: Recipe.Target(base: base, name: kind.name, wires: wires, key: key))
        }
        // Each engine as chats meet it, and the harnesses it does not start through the app's recipes.
        let refused = ["hermes": files, "openclaw": files]
        let engines: [(name: String, engine: FakeEngine, none: [String: String])] = [
            ("oMLX", engine(.omlx, key: key), Dictionary(uniqueKeysWithValues: Harness.known.filter(\.integrated).map { ($0.id, oMLX) })),
            ("Ollama", engine(.ollama), refused),
            ("an endpoint", engine(.endpoint), refused),
            ("an endpoint with a key", engine(.endpoint, key: key), refused.merging(["copilot": "it reads a key only from its own file"]) { $1 }),
        ]
        var asking: Set<String> = [], keyed: Set<String> = []
        for (name, engine, none) in engines {
            let table = "Starting it on \(name)"
            walk.table(table, file, none: none) { EngineRun.refusal($0, on: engine) == nil }
            for id in walk.ids {
                if let why = EngineRun.refusal(id, on: engine) {
                    walk.expect(why.contains(Harness.named(id).name), id, table, file, "is refused without its name: \(why)")
                    continue
                }
                for (place, start) in [("the terminal", []), ("the Chat view", chatWords(id))] + (id == "vibe" ? [("the Chat view, before its agent,", VibeLeft.words)] : []) where place == "the terminal" || ChatSurface.offered(id) {
                    let folder = root.appendingPathComponent("recipes/\(name)-\(id)-\(start.first ?? "")"), words = start + ["--of-the-folder"]
                    func expect(_ good: Bool, _ what: String) { walk.expect(good, id, table, file, "in \(place) " + what) }
                    // What a chat in the window has: the hooks' helper and socket, where the harness is given them.
                    let setup = HookWiring.Setup(helper: "/opt/shellstar-hook", socket: "/tmp/h.sock", files: folder.appendingPathComponent("hooks").path)
                    var values = HookWiring.environment(tool: id, setup: setup, base: [:])
                    values["SHELLSTAR_OLLAMA"] = "/usr/bin/true"
                    values[Recipe.qwenSettingsVariable] = "/nowhere/settings.json"  // Not this Mac's own.
                    let plan: EngineRun.Plan
                    switch EngineRun.plan(EngineRun.Launch(tool: id, model: model, words: words), on: engine, context: 65536,
                                          models: [(model, 65536)], folder: folder, environment: values) {
                    case .success(let made): plan = made
                    case .failure(let why): expect(false, "does not start: \(why.text)"); continue
                    }
                    let own = id == "claude" && engine.kind == .ollama  // Ollama's own launcher starts Claude Code.
                    let agent = id == "vibe" && !start.isEmpty          // Mistral Vibe's ACP agent is a program of its own, without words.
                    expect(plan.program == (own ? "/usr/bin/true" : agent ? "vibe-" + start[0] : id), "starts \(plan.program)")
                    expect(agent || follows(words, in: plan.arguments), "is not given these words in this order: \(words.joined(separator: " "))")
                    let kept = written(in: folder), all = plan.arguments + plan.environment.values + kept
                    expect(all.contains { $0.contains(model) }, "is not told the model")
                    expect(own || all.contains { $0.contains("127.0.0.1:9911") }, "is not told the engine's address")
                    guard engine.target?.key.isEmpty == false else { continue }
                    expect(!(plan.arguments + kept).contains { $0.contains(key) }, "has the engine's key in its arguments or in a file")
                    if engine.kind == .endpoint {
                        if plan.environment.values.contains(where: { $0.contains(key) }) { keyed.insert(id) } else { asking.insert(id) }
                    }
                }
            }
        }
        // Who asks the app for the key, and who has it in the environment, as Settings says it.
        walk.expect(asking.isDisjoint(with: keyed), "-", "The endpoint's key", file,
                    "is asked for in one mode and given in the other: \(asking.intersection(keyed))")
        let help = SettingsCatalog.rows.first { $0.id == "endpoint-key" }?.help ?? ""
        walk.same("The endpoint's key, asked for", "Sources/SettingsCatalog.swift", named(help.between("this window.", "for it as they start") ?? ""),
                  asking, "the recipes")
        walk.same("The endpoint's key, in the environment", "Sources/SettingsCatalog.swift",
                  named(help.between("as they start;", "get it in their environment") ?? ""), keyed, "the recipes")
        walk.sentence("The endpoint's key, asked for", "Sources/SettingsView.swift", from: "goes to chats in this window:", to: "ask for it", asking, "the recipes")
        for id in asking {
            walk.expect(HookWiring.harnesses.union(HookWiring.asking).contains(id), id, "The hooks' socket and helper", "Sources/HookWiring.swift",
                        "asks the app for the key, and has no helper to ask with")
        }

        // The API that Check Setup tests is the one the harness's recipe needs.
        let probe = "Sources/CheckSetupProbe.swift", starts = Set(walk.ids).subtracting(refused.keys)
        for id in walk.ids where starts.contains(id) {
            let ways: [(Recipe.Wires, ToolProbe.Route)] = [(.messages, .messages), (.responses, .responses), (.chat, .chat)]
            let works = ways.filter { EngineRun.refusal(id, on: engine(.endpoint, wires: $0.0)) == nil }
            walk.expect(!works.isEmpty, id, "The API Check Setup tests", probe, "no single API of an endpoint starts it")
            for (wires, route) in works {
                let tested = ToolProbe.route(for: id, kind: .endpoint, wires: wires)
                walk.expect(tested == route, id, "The API Check Setup tests", probe, "\(tested.rawValue) is tested, and its chats use \(route.rawValue)")
            }
        }
        walk.note("The API Check Setup tests", probe)
        let catalogs = try Dictionary(uniqueKeysWithValues: walk.ids.map { ($0, try Catalog.parse(list, tool: $0, settings: LocalSettings(), defaultID: large)) })
        walk.table("The window Check Setup compares", "Sources/CheckSetup.swift", of: starts,
                   none: ["qwen": "it learns the window from a settings file that the recipe may not be able to read"]) {
            Checks.window(tool: $0, engine: engine(.endpoint), catalog: catalogs[$0]!, model: large, options: "", claude: [], files: []) != nil
        }
    }

    // MARK: The Harness Benchmark

    private static func tablesOfTheBenchmark(_ walk: inout HarnessWalk, _ root: URL) throws {
        let supported = Set(BenchHarness.supported.map(\.id)), file = "Sources/BenchRunner.swift"
        walk.table("Benchmark", file, none: ["hermes": "its tools run outside the benchmark's sandbox"], names: supported) { supported.contains($0) }
        walk.table("Its headless words", file, of: supported) { id in
            let words = BenchHarness.named(id)?.arguments(prompt: "Do it", model: "shellstar/M", turns: 77) ?? []
            return words.contains("Do it") && words.contains("77") == BenchHarness.named(id)?.takesTurns
        }
        walk.cases("Reading its events", "Sources/BenchTrace.swift", from: "switch kind {", to: "default:",
                   supported.subtracting(["openclaw"]), "`BenchHarness.supported` without OpenClaw, whose one document `gather` reads")

        // Where each keeps its files in a run: in the run's own home, and nowhere of the person's.
        let homes = ["claude": "CLAUDE_CONFIG_DIR", "codex": "CODEX_HOME", "opencode": "OPENCODE_TEST_HOME", "pi": "PI_CODING_AGENT_DIR", "qwen": "QWEN_HOME",
                     "omp": "PI_NATIVES_DIR", "goose": "XDG_CONFIG_HOME", "vibe": "VIBE_HOME", "copilot": "COPILOT_HOME", "openclaw": "OPENCLAW_HOME"]
        let cell = BenchSandbox.Cell(folder: root.appendingPathComponent("cell"))
        walk.table("Its home in a run", "Sources/BenchSandbox.swift", of: supported, names: homes.keys) { id in
            let values = BenchSandbox.environment(cell).merging(BenchHarness.named(id)?.folders(home: cell.home, user: "/Users/someone") ?? [:]) { $1 }
            return homes[id].flatMap { values[$0] }?.hasPrefix(cell.home.path) == true
        }

        // A task of the person's own has its answer in the chat it was kept from: no run may read any harness's records.
        walk.table("Records out of a run's reach", "Sources/BenchOwn.swift", names: OwnPlaces.records.keys,
                   missing: "has no place in `OwnPlaces.records`, so a run could read its chats, where the answer to a task of the person's own is") {
            OwnPlaces.records[$0]?.isEmpty == false
        }

        // Started on every engine, and named to it as its launch names it.
        let endpoint = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:9911", wires: ["messages", "responses", "chat"]), key: "",
                                      helper: "/opt/Shellstar", live: EndpointLive())
        let ollama = OllamaEngine(base: URL(string: "http://127.0.0.1:9911")!, helper: "/opt/Shellstar", folder: root)
        for (name, engine) in [("oMLX", BenchEngine.omlx(cli: "/opt/omlx-cli", settings: { nil }, direct: true)),
                               ("Ollama", BenchEngine.make(ollama, direct: true)), ("an endpoint", BenchEngine.make(endpoint, direct: true))] {
            walk.table("Benchmark on \(name)", "Sources/BenchEngine.swift", of: supported) { engine.launch($0, "M")?.contains($0) == true }
        }

        // The recipes that write a file as they start: a run cannot, so `BenchEngine.ready` writes theirs before it.
        let target = FakeEngine(kind: .endpoint, answer: { _ in Catalog(state: .ready) },
                                target: Recipe.Target(base: "http://127.0.0.1:9911", name: "Proxy", key: "token"))
        let writing = walk.ids.filter { id in
            let folder = root.appendingPathComponent("bench/\(id)"), home = root.appendingPathComponent("bench-home/\(id)")
            _ = EngineRun.plan(EngineRun.Launch(tool: id, model: "M"), on: target, context: 65536, models: [("M", 65536)], folder: folder,
                               environment: ["COPILOT_HOME": home.path, Recipe.keyVariable: "token", Recipe.qwenSettingsVariable: "/nowhere/settings.json"],
                               benchmark: true)
            return !written(in: folder).isEmpty || !written(in: home).isEmpty
        }
        walk.literals("Files written before a run", "Sources/BenchEngine.swift", from: "static func ready(", to: ".contains(tool)",
                      Set(writing), "the recipes that write a file")
    }

    // MARK: The launcher script

    private static func tablesOfTheScript(_ walk: inout HarnessWalk, _ root: URL) throws {
        let file = "Shellstar.command", chat = ChatSurface.harnesses
        let text = walk.text(file), names = ["check_native", "acp_folder_words", "set_launcher"]
        var script = "PATH=/usr/bin:/bin\n"
        for name in names {
            guard let body = text.between("\n\(name)() {", "\n}\n") else {
                return walk.expect(false, "-", "The launcher script", file, "has no `\(name)` where these checks read it")
            }
            script += "\(name)() {\(body)\n}\n"
        }
        let tools = walk.ids.joined(separator: " "), samples = Set(ids.values).sorted()
        let plans = walk.ids.map { id in
            let words = InstructionWiring.plan(tool: id, files: InstructionFiles(folder: "/"), readsClaude: false, personal: "Mine",
                                               personalFile: "/own/mine.md", base: [:]).words
            return "\(id)) INSTRUCTION_WORDS=(\(words.map { HermesBrowser.quoted($0) }.joined(separator: " "))) ;;"
        }
        script += """
            HELPER=/opt/Shellstar; OMLX_CLI=/opt/omlx-cli; RUNNER=("$OMLX_CLI"); ENGINE=omlx
            OWN_IDS=(\(Harness.known.filter { !$0.integrated }.map(\.id).joined(separator: " ")))
            for tool in \(tools); do
              for id in \(samples.joined(separator: " ")); do
                check_native --native resume / M "$tool" "$id" && echo "opens $tool $id"
              done
              PIPED=0; PIPE_WORDS=(); set_launcher "$tool"; echo "terminal $tool ${LAUNCHER[*]}"
              PIPED=1; PIPE_WORDS=(acp); set_launcher "$tool"; echo "chat $tool ${LAUNCHER[*]}"
              case $tool in \(plans.joined(separator: " ")) esac
              POST_WORDS=(stray); acp_folder_words "$tool" 2>/dev/null
              ((${#POST_WORDS[@]})) && echo "stray $tool"
              ((${#INSTRUCTION_WORDS[@]})) && echo "instructed $tool"
            done
            exit 0

            """
        let place = root.appendingPathComponent("script")
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let url = place.appendingPathComponent("tables.sh"), pipe = Pipe(), process = Process()
        try script.write(to: url, atomically: true, encoding: .utf8)
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [url.path]
        process.environment = ["TMPDIR": place.path, "HOME": place.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        try process.run()
        let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
        process.waitUntilExit()
        walk.expect(process.terminationStatus == 0, "-", "The launcher script", file, "its functions ended with status \(process.terminationStatus)")
        func line(_ kind: String, _ id: String) -> String? {
            said.first { $0.hasPrefix("\(kind) \(id) ") || $0 == "\(kind) \(id)" }.map { String($0.dropFirst("\(kind) \(id) ".count)) }
        }

        for id in walk.ids {
            for sample in samples {
                let opens = said.contains("opens \(id) \(sample)"), app = Harness.named(id).arguments(.resume, session: sample) != nil
                walk.expect(opens == app, id, "Conversation ids", file,
                            "`check_native` \(opens ? "takes" : "refuses") \(sample), and the app \(app ? "takes" : "refuses") it")
            }
            // Oh My Pi, Qwen Code and Goose through the app's helper, the others through omlx-cli; OpenCode's agent asks through both.
            let start = Harness.named(id).integrated ? "/opt/omlx-cli" : "/opt/Shellstar --run omlx"
            walk.expect(line("terminal", id) == start, id, "Starting it on oMLX", file, "`set_launcher` starts \(line("terminal", id) ?? "nothing")")
            guard chat.contains(id) else { continue }
            walk.expect(line("chat", id) == (id == "opencode" ? "/opt/Shellstar --asks " : "") + start, id, "Starting it on oMLX", file,
                        "`set_launcher` starts \(line("chat", id) ?? "nothing") in the Chat view")
        }
        // Claude Code is the same program in its terminal, with the same options: its words may stay.
        walk.table("The folder's own words in the Chat view", file, of: chat.subtracting([Harness.standard]),
                   missing: "is passed the Launch Options written for its terminal") { !said.contains("stray \($0)") }
        // oMLX knows no ACP agent. Copilot CLI's and OpenCode's are their own programs with a word; the others need a stand-in.
        let stand = (text.between("stand_in() {", "\n}\n") ?? "").matches(of: #/\n +([a-z|]+)\) /#)
            .flatMap { $0.1.split(separator: "|").map(String.init) }
        walk.table("The ACP agent on oMLX", file, of: AcpHarness.harnesses.filter { Harness.named($0).integrated },
                   none: ["copilot": "the same program with a word", "opencode": "the same program with a word"], names: stand) {
            stand.contains($0)
        }
        // A word that `goose acp` and its like would end at.
        for id in walk.ids where chat.contains(id) && chatWords(id).first == "acp" {
            walk.expect(!said.contains("instructed \(id)"), id, "Just for Me's words", file, "`\(id) acp` is given its terminal's words for them")
        }
    }

    // MARK: The documents

    private static func tablesOfTheDocuments(_ walk: inout HarnessWalk, _ root: URL) {
        let guide = "docs/guide.md", works = "docs/how-it-works.md", readme = "README.md"
        let all = Set(walk.ids), others = all.subtracting([Harness.standard]), known = Harness.known
        let recipes = "`Recipe.refusal`"
        let endpoint = FakeEngine(kind: .endpoint, answer: { _ in Catalog(state: .ready) }, target: Recipe.Target(base: "http://127.0.0.1:1", name: "E"))
        let refused = Set(walk.ids.filter { EngineRun.refusal($0, on: endpoint) != nil })
        let untold = Set(walk.ids.filter { toldOfTheBrowser($0, root).isEmpty })

        walk.sentence("README: the harnesses", readme, from: "The harnesses are ", to: "; where npm", all, "`Harness.known`")
        walk.sentence("README: what it uses", readme, from: "- The harnesses it starts:", to: "\n", all, "`Harness.known`")

        walk.sentence("Guide: the harnesses", guide, from: "from the harness's button in a project's field lists the others:", to: ".", others, "`Harness.known`")
        walk.sentence("Guide: Compact", guide, from: "It is offered for", to: ", whose own command",
                      Set(known.filter { !$0.compact.isEmpty }.map(\.id)), "`Harness.compact`")
        walk.sentence("Guide: Interrupt", guide, from: "It is not offered for", to: ", which stop a turn", Set(walk.ids.filter { StuckKeys.escapes($0) == nil }),
                      "`StuckKeys.escapes`")
        walk.sentence("Guide: checked in the Chat view", guide, from: "- The Chat view was checked with", to: ", and the terminal with", ChatSurface.harnesses, "`ChatSurface.harnesses`")
        walk.sentence("Guide: other engines", guide, from: "the app sets up each harness itself:", to: ", each from", all.subtracting(refused), recipes)
        walk.sentence("Guide: not on other engines", guide, from: "each from what the server answers.", to: "can be set up only", refused, recipes)
        walk.sentence("Guide: the page of an agent", guide, from: "also after you quit the app. This is there for", to: ".", AgentRecords.harnesses, "`AgentRecords.harnesses`")
        walk.sentence("Guide: what an agent's command prints", guide, from: "What a command prints comes as it runs with", to: ", and once it has ended", AgentPageWords.prints, "`AgentPageWords.prints`")
        walk.sentence("Guide: the browser", guide, from: "go on working beside it. Only", to: "has no browser yet", untold, "`BrowserWiring`")
        walk.sentence("Guide: the benchmark", guide, from: "\nClaude Code, Codex", to: "take part", Set(BenchHarness.supported.map(\.id)),
                      "`BenchHarness.supported`")
        walk.sentence("Guide: not on npm", guide, from: "\n- Hermes", to: "are not on npm", Set(known.filter { $0.package.isEmpty }.map(\.id)),
                      "`Harness.package`")
        // "about 6K for Pi, 9K for Goose, 13K for OpenCode and Qwen Code …", as `HarnessStart` works them out.
        let start = walk.text(guide).between("sends its own instructions and its tools before your first word: about", "with room") ?? ""
        for match in start.matches(of: /(\d+)K for ([^\d]+)/) {
            for id in named(String(match.2)) {
                let needs = HarnessStart.needs(id).map { $0 / 1024 }
                walk.expect(needs == Int(match.1), id, "Guide: what it needs to start", guide,
                            "says \(match.1)K, and `HarnessStart` \(needs.map { "\($0)K" } ?? "nothing")")
            }
        }
        walk.same("Guide: what it needs to start", guide, named(start), Set(HarnessStart.characters.keys), "`HarnessStart.characters`")

        walk.rows("How it works: instructions", works, under: "| Harness | The person's own |", all, "`Harness.known`")
        walk.rows("How it works: no instructions", works, under: "| Harness | The person's own |", where: { $0.hasPrefix(" nothing") },
                  all.subtracting(ProjectInstructions.personalHarnesses), "`ProjectInstructions.personalHarnesses`")
        walk.rows("How it works: the browser", works, under: "| Harness | What the chat starts with |", all, "`Harness.known`")
        walk.rows("How it works: without the browser", works, under: "| Harness | What the chat starts with |", where: { $0.hasPrefix(" The two variables alone") },
                  untold, "`BrowserWiring`")
        walk.rows("How it works: browser tools without asking", works, under: "| Harness | Added |", all, "`Harness.known`")
        walk.rows("How it works: hooks", works, under: "| Harness | What the chat starts with | What the app learns |",
                  HookWiring.harnesses, "`HookWiring.harnesses`")
        walk.sentence("How it works: other engines", works, from: "\n- **Goose** gets its OpenAI provider", to: "are set up only", refused.union(["goose"]), recipes)
    }

    // MARK: The tables that nobody walks

    /// Files of Sources that name three harnesses or more, and are no table that every harness must be in.
    nonisolated private static let notTables = [
        "AcpEngine.swift": "what one of them alone says or leaves out, each at its own place: OpenCode's, Mistral Vibe's and Copilot CLI's subagents, questions and stopped calls",
        "BackCrew.swift": "how the three whose agents work on once the call that began them is over say so, each in its own words: Qwen Code, OpenCode 2 and Hermes Agent",
        "ChatConversation.swift": "what an answer that is remembered lets through, for the three whose answers the app words itself",
        "ChatPanels.swift": "renaming, where the harness keeps the name with the conversation",
        "ChatProblems.swift": "the command that signs in, where the harness has one",
        "ChatProcess.swift": "one thing each that a start needs: Pi's first message, Codex's trust in the folder, and OpenCode's package and limit",
        "ChatSessionController.swift": "Codex's own commands and first mode, and Pi's modes, which are walked as Modes",
        "EngineRun.swift": "one thing each that a start needs: Claude Code's from Ollama's launcher and its models by tier, and behind a chat's own door to oMLX the provider that Codex's and OpenCode's conversations belong to",
        "KeepPromptSheet.swift": "whose built-in commands a kept prompt may not be named after, for the three that the app keeps a list of its own for: Claude Code, Codex and Pi",
        "LocalServices.swift": "whose own service on this Mac is not shut for its chats: OpenClaw's and Hermes Agent's, and which gets a port of the app's",
        "NetworkGateway.swift": "the three that leave a program of their own running for all their chats: two gateways, and Oh My Pi's",
        "PickerState+ExactContext.swift": "whose context says more than its total: Claude Code's own count, Codex's rollout, and where the app has Mistral Vibe compact",
    ]

    private static func tablesNobodyWalks(_ walk: inout HarnessWalk) {
        let table = "Tables of Sources"
        walk.note(table, "Sources")
        for name in ((try? fm.contentsOfDirectory(atPath: "Sources")) ?? []).sorted() where name.hasSuffix(".swift") {
            let file = "Sources/" + name, code = walk.text(file).split(separator: "\n").map { line in
                line.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : (line.range(of: " // ").map { String(line[..<$0.lowerBound]) } ?? String(line))
            }.joined(separator: "\n")
            let here = walk.ids.filter { code.contains("\"\($0)\"") }
            if here.count >= 3 {
                walk.expect(walk.files.contains(file) || notTables[name] != nil, here.joined(separator: ", "), table, file,
                            "they are named here, and Tests/HarnessTableTests.swift does not walk it: add the table, or its reason to `notTables`")
            }
            if notTables[name] != nil {
                walk.expect(here.count >= 3, "-", table, file, "names fewer than three harnesses now: take it out of `notTables`")
            }
        }
    }

    // MARK: What the walk itself does

    /// A missing entry, a name nobody knows, a mark and a mark that is out of date, each in a walk of its own.
    private static func harnessWalkItself() {
        var walk = HarnessWalk()
        walk.table("Colors", "Sources/Colors.swift", none: ["pi": "it has none", "goose": "it has none"], names: ["claude", "gemini"]) { $0 != "vibe" && $0 != "pi" }
        let lines = walk.misses.map(\.line)
        check(lines == ["gemini · Colors · Sources/Colors.swift: is named, and `Harness.known` has no such harness",
                        "vibe · Colors · Sources/Colors.swift: has no entry, and no reason in Tests/HarnessTableTests.swift why not",
                        "goose · Colors · Sources/Colors.swift: has an entry, though Tests/HarnessTableTests.swift says: it has none"],
              "Harness tables: a miss names the harness, the table and the file in one line: \(lines)")
        let gemini = HarnessGap("gemini", "Colors", "a stranger"), goose = HarnessGap("goose", "Colors", "too many")
        let vibe = HarnessGap("vibe", "Colors", "too few"), stale = HarnessGap("codex", "Colors", "mended")
        let marked = walk.sorted([gemini, goose, vibe, stale])
        check(marked.open.isEmpty && marked.known.count == 3 && marked.stale == [stale] && walk.sorted([gemini]).open.map(\.harness) == ["vibe", "goose"],
              "Harness tables: a marked gap fails nothing, and a mark whose gap is gone does")
    }

    // MARK: Helpers

    /// The harnesses a text names, as the documents and Settings do, by their names or their short ones. The longest
    /// name goes first: "Oh My Pi" does not name Pi.
    nonisolated static func named(_ text: String) -> Set<String> {
        var rest = text, found: Set<String> = []
        let words = Harness.known.flatMap { [($0.name, $0.id), ($0.short, $0.id)] }.sorted { $0.0.count > $1.0.count }
        for (word, id) in words {
            guard let pattern = try? Regex(#"\b"# + word + #"\b"#), rest.contains(pattern) else { continue }
            rest.replace(pattern, with: "-")
            found.insert(id)
        }
        return found
    }
    /// Whether `words` are all in `list`, in their order.
    private static func follows(_ words: [String], in list: [String]) -> Bool {
        var rest = list[...]
        for word in words {
            guard let at = rest.firstIndex(of: word) else { return false }
            rest = rest[(at + 1)...]
        }
        return true
    }
    /// What the files of a folder say.
    private static func written(in folder: URL) -> [String] {
        (fm.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { ($0 as? URL).flatMap { try? String(contentsOf: $0, encoding: .utf8) } }) ?? []
    }
}

/// A gap in a harness's tables that is known and not mended yet: the harness, the table by its name in the walk, and why.
struct HarnessGap: Equatable, Sendable {
    let harness: String, table: String, why: String
    init(_ harness: String, _ table: String, _ why: String) { (self.harness, self.table, self.why) = (harness, table, why) }
}

/// A walk of every known harness through one table after another. It fails at the end, with a line for each miss.
struct HarnessWalk {
    struct Miss {
        let harness: String, table: String, file: String, what: String
        var line: String { "\(harness) · \(table) · \(file): \(what)" }
    }
    let ids = Harness.known.map(\.id)
    private(set) var tables: [String] = []
    private(set) var files: Set<String> = []
    private(set) var misses: [Miss] = []

    /// A table that was walked, for the list of what was, and its file.
    mutating func note(_ table: String, _ file: String) {
        if !tables.contains(table) { tables.append(table) }
        files.insert(file)
    }
    mutating func expect(_ good: Bool, _ harness: String, _ table: String, _ file: String, _ what: String) {
        note(table, file)
        if !good { misses.append(Miss(harness: harness, table: table, file: file, what: what)) }
    }
    /// One table: each harness has an entry, or `none` says why it has not. `those` are the harnesses it is for, all of
    /// them unless it says otherwise, and `names` what the table has entries for, which must be harnesses. `missing` is
    /// what a miss says of a harness without one.
    mutating func table(_ table: String, _ file: String, of those: Set<String>? = nil, none: [String: String] = [:],
                        names: some Sequence<String> = [String](),
                        missing: String = "has no entry, and no reason in Tests/HarnessTableTests.swift why not", has: (String) -> Bool) {
        note(table, file)
        for name in Set(names).union(none.keys).subtracting(ids).sorted() {
            expect(false, name, table, file, "is named, and `Harness.known` has no such harness")
        }
        for id in ids where those?.contains(id) != false {
            switch (has(id), none[id]) {
            case (false, nil): expect(false, id, table, file, missing)
            case (true, let why?): expect(false, id, table, file, "has an entry, though Tests/HarnessTableTests.swift says: \(why)")
            default: break
            }
        }
    }
    /// Two lists of the same harnesses: this one, and the one that `other` has.
    mutating func same(_ table: String, _ file: String, _ listed: Set<String>, _ expected: Set<String>, _ other: String) {
        note(table, file)
        for id in expected.subtracting(listed).sorted() { expect(false, id, table, file, "is missing, and \(other) has it") }
        for id in listed.subtracting(expected).sorted() { expect(false, id, table, file, "is named, and \(other) does not have it") }
    }

    // MARK: Read from a file

    func text(_ file: String) -> String { (try? String(contentsOfFile: file, encoding: .utf8)) ?? "" }
    /// The part of a file between two texts. Nil is a miss: the check has to be pointed at the new place.
    private mutating func part(_ table: String, _ file: String, from start: String, to end: String) -> String? {
        let part = text(file).between(start, end)
        expect(part != nil, "-", table, file, "“\(start)” … “\(end)” is not there any more: say in Tests/HarnessTableTests.swift where it went")
        return part
    }
    private func quoted(_ text: some StringProtocol) -> Set<String> { Set(String(text).matches(of: /"([a-z][a-z0-9_]*)"/).map { String($0.1) }) }
    /// The harnesses that the `case`s of a switch name, for one that can't be asked: it is private, or it reads the person's records.
    mutating func cases(_ table: String, _ file: String, from start: String, to end: String, _ expected: Set<String>, _ other: String) {
        guard let part = part(table, file, from: start, to: end) else { return }
        let labels = part.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("case ") }
            .map { quoted($0.prefix { $0 != ":" }) }.reduce(Set<String>()) { $0.union($1) }
        same(table, file, labels.intersection(ids), expected, other)
    }
    /// The harnesses in a list written out in the source.
    mutating func literals(_ table: String, _ file: String, from start: String, to end: String, _ expected: Set<String>, _ other: String) {
        guard let part = part(table, file, from: start, to: end) else { return }
        same(table, file, quoted(part).intersection(ids), expected, other)
    }
    /// The harnesses a sentence names, with the words it is found by.
    mutating func sentence(_ table: String, _ file: String, from start: String, to end: String, _ expected: Set<String>, _ other: String) {
        guard let part = part(table, file, from: start, to: end) else { return }
        same(table, file, Tests.named(start + part), expected, other)
    }
    /// The harnesses in the first column of a table of a document, in the rows whose second column is `wanted`.
    mutating func rows(_ table: String, _ file: String, under head: String, where wanted: (String) -> Bool = { _ in true },
                       _ expected: Set<String>, _ other: String) {
        guard let part = part(table, file, from: "\n" + head, to: "\n\n") else { return }
        let rows = part.split(separator: "\n").map { $0.split(separator: "|", omittingEmptySubsequences: false).map(String.init) }
            .filter { $0.count > 2 && $0[0].isEmpty && !$0[1].contains("---") && wanted($0[2]) }
        same(table, file, rows.reduce(Set<String>()) { $0.union(Tests.named($1[1])) }, expected, other)
    }

    // MARK: The end of the walk

    /// The misses that nobody marked, those that somebody did, and the marks whose gap is gone.
    func sorted(_ gaps: [HarnessGap]) -> (open: [Miss], known: [(miss: Miss, why: String)], stale: [HarnessGap]) {
        func gap(_ miss: Miss) -> HarnessGap? { gaps.first { $0.harness == miss.harness && $0.table == miss.table } }
        return (misses.filter { gap($0) == nil }, misses.compactMap { miss in gap(miss).map { (miss, $0.why) } },
                gaps.filter { gap in !misses.contains { $0.harness == gap.harness && $0.table == gap.table } })
    }
    @MainActor func finish(_ gaps: [HarnessGap]) {
        let (open, known, stale) = sorted(gaps)
        let gone = Set(open.map(\.table) + known.map(\.miss.table))
        for table in tables where !gone.contains(table) { Tests.check(true, "Harness tables: \(table)") }
        for (miss, why) in known { print("KNOWN \(miss.line). \(why)") }
        for miss in open { print("MISS  " + miss.line) }
        for gap in stale { print("MISS  \(gap.harness) · \(gap.table) · Tests/HarnessTableTests.swift: is mended, so take its mark out of `harnessGaps`") }
        let count = open.count + stale.count
        Tests.check(count == 0, count == 0 ? "Harness tables: \(ids.count) harnesses in \(tables.count) tables, and \(known.count) known gaps"
                    : "Harness tables: \(count) to put right, each in a MISS line above")
    }
}

private extension String {
    /// What stands between the first `start` and the next `end` after it.
    func between(_ start: String, _ end: String) -> String? {
        guard let first = range(of: start), let last = range(of: end, range: first.upperBound..<endIndex) else { return nil }
        return String(self[first.upperBound..<last.lowerBound])
    }
}
