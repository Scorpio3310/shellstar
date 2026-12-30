import SwiftUI
import AppKit

// The status bar under a chat, and the inks it shares with the whole window (`ChatInk`).
extension Tests {
    /// SHELLSTAR_TEST_ONLY=statusbar runs these alone.
    @MainActor static func statusBarChecks(_ temp: URL) async throws {
        inkChecks()
        composerChecks()
        wordChecks()
        let root = temp.appendingPathComponent("statusbar", isDirectory: true)
        try await countChecks(root)
        try await countedChecks(root)
        try await silenceChecks(root)
        try await memoryChecks(root)
        try await otherEngineChecks(root)
        try await otherListChecks(root)
        try sourceChecks()
        try await sourceBarChecks(root)
    }

    /// Where the bar has each of its figures from, on every engine the app knows: what Settings, the bar's menu and the guide say of it.
    @MainActor private static func sourceChecks() throws {
        func known(_ name: String) -> (any Engine)? { Engines.known.first { $0.called == name } }
        let names = Engines.known.map(\.called)
        check(Set(names).count == names.count && names.last == "your server" && Set(names).isSuperset(of: EngineKind.allCases.filter { $0 != .endpoint }.map(\.name))
              && Set(names).isSuperset(of: EndpointPreset.allCases.filter { $0 != .generic }.map(\.name)), "Each engine and each server that is recognized, once: \(names)")
        guard let omlx = known("oMLX"), let ollama = known("Ollama"), let llama = known("llama-server"), let studio = known("LM Studio"), let other = known("your server") else { return check(false, "The engines are there") }
        func sources(_ engine: any Engine) -> [StatusSource] { [.speed, .prefill, .modelMemory].map { (kind: StatusItem.Kind) in kind.source(on: engine) } }
        check(sources(omlx) == [.engine, .engine, .engine] && sources(ollama) == [.counted, .timed, .engine] && sources(llama) == [.engine, .engine, .measured]
              && sources(studio) == [.counted, .timed, .measured] && sources(other) == [.counted, .timed, .measured], "What each engine says itself, and what \(appName) counts, times and measures")
        let same: [StatusItem.Kind] = [.model, .effort, .context, .cpu, .gpu, .memory]
        check(Engines.known.allSatisfy { engine in same.allSatisfy { $0.source(on: engine) == .anywhere && $0.note(on: engine) == nil && $0.remark(on: engine, terminal: true) == nil }
                  && StatusItem.Kind.modelMemory.note(on: engine) == nil }, "What every engine fills has no line of its own")

        // The page's lines: who says it, and what there is with the engine in use where that one doesn't.
        let tellers = StatusItem.Kind.speed.tellers
        check(tellers.hasPrefix("oMLX") && tellers.contains("llama-server") && !tellers.contains("Ollama") && !tellers.contains("LM Studio"), "Who says the speeds: \(tellers)")
        check(StatusItem.Kind.speed.note(on: omlx) == "From \(tellers). With others an estimate, in the Chat view only."
              && StatusItem.Kind.speed.note(on: ollama) == "From \(tellers). With Ollama an estimate, in the Chat view only."
              && StatusItem.Kind.prefill.note(on: llama) == "From \(tellers). With others after a reply at most, in the Chat view only."
              && StatusItem.Kind.prefill.note(on: other) == "From \(tellers). With your server after a reply at most, in the Chat view only.",
              "Settings names the engines that say a speed, and the one in use where it doesn't")
        func away(_ preset: EndpointPreset) -> any Engine {
            EndpointEngine(settings: EndpointSettings(url: "http://192.0.2.7:8080", confirmed: "http://192.0.2.7:8080", preset: preset), key: "", helper: "", live: EndpointLive())
        }
        check(StatusItem.Kind.modelMemory.note(on: away(.lmstudio)) == "The size of its weights, as LM Studio is on another computer."
              && StatusItem.Kind.modelMemory.note(on: away(.generic)) == "Not known, as your server is on another computer.", "Of a server on another computer it says what can be known of its memory")

        // The bar's own menu: a second line only where this chat's engine doesn't say it, and the switch works all the same.
        var lists: [NSWindow] = []
        defer { for list in lists { list.contentView = nil; list.close() } }
        func menu(_ engine: any Engine, terminal: Bool, choose: @escaping (StatusItem.Kind, Bool) -> Void = { _, _ in }) -> [Element] {
            let list = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 420), styleMask: .borderless, backing: .buffered, defer: false)
            list.isReleasedWhenClosed = false
            list.contentView = NSHostingView(rootView: VStack { StatusBarMenu(chosen: StatusItem.Kind.standard, choose: choose, remark: { $0.remark(on: engine, terminal: terminal) }) })
            list.contentView?.layoutSubtreeIfNeeded()
            lists.append(list)
            return elements(list).filter { $0.role == "AXCheckBox" }
        }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        func lines(_ engine: any Engine, terminal: Bool) -> [String] { menu(engine, terminal: terminal).map { $0.text.replacingOccurrences(of: "\n", with: ", ") } }
        let plain = StatusItem.Kind.allCases.map(\.title)
        func with(_ speed: String, _ prefill: String) -> [String] { plain.map { $0 == "Writing Speed" ? $0 + ", " + speed : $0 == "Reading Speed" ? $0 + ", " + prefill : $0 } }
        check(lines(omlx, terminal: true) == plain && lines(llama, terminal: false) == plain, "An engine that says all has a menu of plain names: \(lines(omlx, terminal: true))")
        check(lines(ollama, terminal: true) == with("Not from Ollama", "Not from Ollama"), "In a terminal the menu says what doesn't come from Ollama: \(lines(ollama, terminal: true))")
        check(lines(ollama, terminal: false) == with("An estimate with Ollama", "After a reply at most with Ollama"), "And in the Chat view what there is instead: \(lines(ollama, terminal: false))")
        var chose: [StatusItem.Kind] = []
        let switches = menu(ollama, terminal: true) { kind, _ in chose.append(kind) }
        check(switches.count == plain.count && switches.allSatisfy(\.enabled) && switches[4].press() == true && chose == [.prefill], "One that this engine doesn't say can be switched all the same: \(chose)")

        // The guide's table has a column for each, and in the bar's rows the same as the app says.
        let text = try String(contentsOfFile: "docs/guide.md", encoding: .utf8)
        func cells(_ line: String) -> [String] { line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
        guard let start = text.range(of: "What each engine tells the window:\n\n") else { return check(false, "The guide has the table of the engines") }
        let table = text[start.upperBound...].components(separatedBy: "\n").prefix { $0.hasPrefix("|") }.map(cells)
        let columns = (table.first ?? []).dropFirst().map { $0 == "Other servers" ? "your server" : $0 }
        check(Set(columns) == Set(names) && columns.count == names.count, "The guide's table has a column for each engine: \(columns)")
        func words(_ source: StatusSource, _ kind: StatusItem.Kind) -> String {
            switch source {
            case .engine: kind == .modelMemory ? "The model's" : "Yes, live"
            case .counted: "An estimate (≈), in the Chat view"
            case .timed: "After a reply at most, in the Chat view"
            case .measured: "The whole server's, measured on this Mac"
            case .anywhere, .weights, .unknown: "-"
            }
        }
        for kind in [StatusItem.Kind.speed, .prefill, .modelMemory] {
            let row = table.first { $0.first == kind.title + " in the status bar" }.map { Array($0.dropFirst()) } ?? []
            check(row == columns.map { name in known(name).map { words(kind.source(on: $0), kind) } ?? "-" }, "The guide says of \(kind.title) what the app says: \(row)")
        }
    }

    /// The bar itself goes by the same: what an engine doesn't say is not there, neither as a zero nor as the figure of another moment.
    @MainActor private static func sourceBarChecks(_ root: URL) async throws {
        let away = ["lmstudio", "generic"].compactMap(EndpointPreset.init).map {
            EndpointEngine(settings: EndpointSettings(url: "http://192.0.2.7:8080", confirmed: "http://192.0.2.7:8080", preset: $0), key: "", helper: "", live: EndpointLive()) as any Engine
        }
        // Each server at an address of this Mac, where it can be measured.
        let here = Engines.known.map { engine in
            guard let server = engine as? EndpointEngine else { return engine }
            return EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:1", preset: server.settings.preset), key: "", helper: "", live: EndpointLive())
        }
        for engine in here + away {
            let says = engine.has(.livePace), words = engine.called + (engine.local ? "" : " elsewhere")
            var catalog = oneModel, services = inert
            catalog.engine = engine.name
            // Only an engine that says what its models take says it of this one: llama-server and LM Studio list the weights alone, and others nothing.
            if !engine.has(.memory) { (catalog.models[0].size, catalog.models[0].footprint) = (engine.has(.details) ? 17 << 30 : nil, nil) }
            let pace = Shared<[String: Pace]?>(says ? [medium: Pace(generation: 52, prompt: 900)] : nil)
            services.pace = { _ in pace.get() }
            services.server = { _, _ in 7 << 30 }
            let (state, chat, _, _) = try windowed(root, "claude", services: services, catalog: catalog, window: engine)
            let typed = OpenChat.still(folder: chat.folder, model: medium, phase: .running, engine: engine)
            state.terminals.add(typed)
            state.show(typed)
            (state.attended, state.onScreen) = (true, true)
            await state.follow()
            await state.weigh()
            func item(_ kind: StatusItem.Kind, _ chat: OpenChat) -> StatusItem? { state.status(of: chat).first { $0.kind == kind } }
            check([.speed, .prefill].allSatisfy { (kind: StatusItem.Kind) in (item(kind, typed)?.live == true) == (kind.source(on: engine) == .engine) && (item(kind, typed) == nil) == !says },
                  "\(words), in a terminal: a speed is there only where the engine says it: \(state.status(of: typed).map(\.said))")
            let memory = item(.modelMemory, typed), source = StatusItem.Kind.modelMemory.source(on: engine)
            check(source == .engine ? memory?.said.hasPrefix("Model ") == true : source == .measured ? memory?.said == "Server 7 GB" : source == .weights ? memory?.help.hasPrefix("The size of the model's weights") == true : memory == nil,
                  "\(words): the memory is the model's, its server's, its weights' or none: \(memory?.said ?? "none")")
            // The engine has nothing to say any more: the live figure goes, and no zero takes its place.
            pace.set(says ? [:] : nil)
            await state.follow()
            check(item(.speed, typed) == nil && item(.prefill, typed) == nil, "\(words): between replies in a terminal there is no figure left over")
            state.show(chat)
            await state.follow()
            check(item(.speed, chat) == nil && item(.prefill, chat) == nil, "\(words): in the Chat view there is none before the first reply")
            for each in state.terminals.chats { state.terminals.close(each) }
        }
    }

    /// What the bar says, the composer leaves out.
    @MainActor private static func composerChecks() {
        let badges = [ModelProfile.Badge.Kind.vision, .thinking, .tools, .window].map { ModelProfile.Badge(kind: $0, text: "", help: "") }
        let blind = [ModelProfile.Badge(kind: .blind, text: "", help: "")]
        check(ChatModelMenu.telling(blind + badges, counted: true, small: false).map(\.kind) == [.blind]
              && ChatModelMenu.telling(badges, counted: false, small: false).map(\.kind) == [.window]
              && ChatModelMenu.telling(badges, counted: true, small: true).map(\.kind) == [.window],
              "Beside the model's name its window stands only where the bar does not say it, or where it is too small")
    }

    /// The bar's words, and what goes first when room is short.
    @MainActor private static func wordChecks() {
        func item(_ kind: StatusItem.Kind, _ text: String, short: String? = nil, pressure: MemoryPressure = .normal) -> StatusItem {
            StatusItem(kind: kind, text: text, short: short, help: "", pressure: pressure)
        }
        let models = #"{"models":[{"id":"\#(medium)","model_type":"llm","loaded":true,"actual_size":18253611008,"max_context_window":262144}]}"#
        guard var catalog = try? Catalog.parse(Data(models.utf8), tool: "claude", settings: LocalSettings(), defaultID: medium) else { return check(false, "The list reads") }
        let load = StatusItem.load(SystemLoad(cpu: 9, gpu: 87, used: 38, total: 64))
        let line = StatusItem.line(launched: medium, facts: ChatFacts(model: medium, effort: "high", tokens: 52 * 1024), catalog: catalog,
                                   recent: [medium: Speed(generation: 58, prompt: 1180)]) + load
        let said = line.map(\.said)
        check(said == [medium, "Effort high", "Context 52K of 256K", "Writes 58 tok/s", "Reads 1180 tok/s", "Model 17 GB", "CPU 9%", "GPU 87%", "Memory 38 of 64 GB"],
              "Every fact in the bar says in words what it is: \(said)")
        check(line.filter(\.marked).map(\.kind) == [.model] && item(.memory, "61 of 64 GB", pressure: .critical).marked
              && item(.context, "230K of 256K", pressure: .warning).marked,
              "So it needs no symbol, but for a name and for a warning")

        // With less and less room: whole facts go, the least telling first; then the words; then the window.
        let bar = line.filter { $0.kind != .model }
        let steps = ChatStatusBar.layouts(bar.count, lead: true).map { layout in
            StatusItem.fitting(bar, count: layout.count).map { $0.said(tight: layout.tight, short: layout.short) }
        }
        let went = zip(steps, steps.dropFirst()).prefix(bar.count - 1).map { wide, narrow in wide.filter { !narrow.contains($0) } }
        check(went == [["Reads 1180 tok/s"], ["Model 17 GB"], ["CPU 9%"], ["Effort high"], ["GPU 87%"], ["Memory 38 of 64 GB"], ["Writes 58 tok/s"]],
              "The least telling goes first when room is short: \(went)")
        check(steps.suffix(4) == [["Context 52K of 256K"], ["52K of 256K"], ["52K"], []], "The context stays longest, and says less at the last: \(steps.suffix(4))")

        // Renamed, and still found and still chosen.
        check(StatusItem.Kind.speed.title == "Writing Speed" && StatusItem.Kind.prefill.title == "Reading Speed"
              && StatusItem.Kind.read("speed\nprefill\nmodel-memory\n") == [.speed, .prefill, .modelMemory]
              && StatusItem.Kind.written([.speed, .prefill]) == "speed\nprefill\n",
              "The speeds are called by what they are, and a choice made under the old names holds")
        let found = SettingsCatalog.search("prefill").flatMap(\.rows).map(\.title)
        check(found.contains("Reading Speed"), "Settings finds Reading Speed by its old name: \(found)")

        // A model that runs elsewhere takes no memory here.
        catalog.models[0].remote = "ollama.com"
        catalog.engine = "Ollama"
        let cloud = StatusItem.line(launched: medium, facts: nil, catalog: catalog).first { $0.kind == .modelMemory }
        check(cloud?.said == "Model in the cloud" && cloud?.help.contains("ollama.com") == true, "A cloud model says so in the place of its memory: \(cloud?.said ?? "-")")
        let listed = ChatModelMenu.note(catalog.models[0])
        check(cloud.map { listed.hasSuffix(" · " + $0.text) } == true && !listed.contains("loaded"), "The composer's model menu says it in the same words: \(listed)")
    }

    /// A window of the app with one chat in the Chat view, run by `engine`.
    @MainActor private static func windowed(_ root: URL, _ harness: String, session: String? = nil, services: Services = inert, catalog: Catalog,
                                            fetch: (@Sendable () async -> Catalog)? = nil, notify: @escaping @MainActor (ChatNotice) -> Void = { _ in },
                                            active: @escaping @MainActor () -> Bool = { true }, window: (any Engine)? = nil, runs: (any Engine)? = nil,
                                            lists: (@Sendable (any Engine, String) async -> Catalog)? = nil)
        throws -> (PickerState, OpenChat, ChatSessionController, FakeChatEngine) {
        let folder = root.appendingPathComponent("site-" + UUID().uuidString.prefix(6), isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let state = PickerState(store: Store(root.appendingPathComponent("config-" + UUID().uuidString.prefix(6))), handoff: { _ in }, chats: { _ in [] },
                                fetch: { if let lists { await lists($0, $1) } else { await fetch?() ?? catalog } }, services: services, engines: { window ?? Engines.make($0, store: $1) })
        state.catalog = catalog
        state.terminals.effects = ChatEffects(active: active, bounce: {}, badge: { _ in }, bell: { _ in }, notify: notify)
        let engine = FakeChatEngine(harness: harness)
        let chat = OpenChat.still(folder: folder.path, model: medium, tool: harness, phase: .running, engine: runs ?? state.engine)
        state.terminals.add(chat)
        let talk = ChatSessionController(harness: harness, folder: folder.path, model: medium, permission: .ask, session: session) { _ in engine }
        chat.enterChat(talk, resting: false)
        talk.recorded = session != nil
        talk.load(nil)
        state.show(chat)
        return (state, chat, talk, engine)
    }
    private static var oneModel: Catalog {
        let models = #"{"models":[{"id":"\#(medium)","model_type":"llm","loaded":true,"actual_size":18253611008,"max_context_window":262144}]}"#
        return (try? Catalog.parse(Data(models.utf8), tool: "claude", settings: LocalSettings(), defaultID: medium)) ?? Catalog(state: .offline)
    }

    /// The context's count: empty for a new chat until its first reply counts it, the last known one once the program has stopped, and
    /// no meter for a longer one while nothing has counted it. And the speed of the newest reply.
    @MainActor private static func countChecks(_ root: URL) async throws {
        let catalog = oneModel
        let (state, chat, talk, engine) = try windowed(root, "codex", catalog: catalog), first = chat
        let (other, resumed, went, counting) = try windowed(root, "codex", session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d", catalog: catalog)
        func context(_ chat: OpenChat) -> StatusItem? { (chat === first ? state : other).status(of: chat).first { $0.kind == .context } }
        func reads(_ chat: OpenChat) -> String { context(chat).map { "\($0.said) \($0.fraction.map { "\($0)" } ?? "no meter")" } ?? "-" }
        check(context(chat)?.said == "Context 256K" && context(chat)?.fraction == 0, "A new chat's context is empty: \(reads(chat))")
        state.recent = [medium: Speed(generation: 61, prompt: 1180)]
        func speeds() -> [String] { state.status(of: chat).filter { [.speed, .prefill].contains($0.kind) }.map(\.said) }
        check(speeds() == ["Writes 61 tok/s", "Reads 1180 tok/s"], "Before the first reply the speeds are the usual ones: \(speeds())")

        try await talk.send("Hi")
        check(await until { !talk.turns.isEmpty } && context(chat)?.fraction == 0 && context(chat)?.said == "Context 256K",
              "The first message leaves the meter where it is until it is counted, and with it the figures beside it: \(reads(chat))")
        await engine.say(.usage(ChatUsage(context: 52 * 1024, window: 256 * 1024)))
        check(await until { context(chat)?.said == "Context 52K of 256K" } && context(chat)?.fraction == 52.0 / 256, "Counted, it says how much: \(reads(chat))")

        talk.meter.heard(EngineTurnActivity(writing: .init(tokens: 64, speed: 47)))
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { talk.status == .idle }, "The turn is over")
        check(speeds() == ["Writes 47 tok/s", "Reads 1180 tok/s"], "The speed is the newest reply's: \(speeds())")
        await engine.say(.ended(error: nil))
        check(await until { chat.over } && state.statusBar(under: chat) && context(chat)?.said == "Context 52K of 256K",
              "The program stopped: the bar stays, with the last known count: \(reads(chat))")
        state.setStatusBar(false)
        check(!state.statusBar(under: chat) && state.status(of: chat).isEmpty && !state.statusBar(under: chat, says: .context), "Turned off, it is gone there too")
        state.setStatusBar(true)

        check(context(resumed)?.said == "Context 256K" && context(resumed)?.fraction == nil && context(resumed)?.counted == false,
              "One gone on with has no empty meter before it is counted, and nothing to open: \(reads(resumed))")
        went.begin()
        check(await until { went.running }, "It goes on")
        await counting.say(.usage(ChatUsage(context: 200 * 1024, window: 256 * 1024)))
        check(await until { context(resumed)?.said == "Context 200K of 256K" } && context(resumed)?.counted == true, "Counted: \(reads(resumed))")
        await counting.say(.compaction(id: "c-1", ChatCompaction(automatic: false, before: 200 * 1024, done: true)))
        check(await until { context(resumed)?.said == "Context 256K" } && context(resumed)?.fraction == nil,
              "Compacted and not counted since, it says no count, and no empty meter: \(reads(resumed))")

        let typed = OpenChat.still(folder: root.path, model: medium, phase: .ended(0), engine: state.engine)
        check(!state.statusBar(under: typed), "Under a terminal that ended the bar goes, as ever")
    }

    /// While a reply comes, on an engine that never says how fast it writes, on one that does and on one that should.
    @MainActor private static func countedChecks(_ root: URL) async throws {
        let ollama = OllamaEngine(base: URL(string: "http://127.0.0.1:1")!, helper: "/nowhere", folder: URL(fileURLWithPath: "/nowhere"))
        let server = EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:1", preset: .llama), key: "", helper: "/nowhere", live: EndpointLive())
        for (words, engine, says) in [("Ollama", ollama as any Engine, nil as Pace?), ("llama-server", server, Pace(generation: 52)), ("a llama-server without its slots", server, nil)] {
            let asked = Shared(0), pace = Shared<[String: Pace]?>(says == nil && engine.kind == .endpoint ? [:] : nil)
            var services = inert
            services.pace = { _ in asked.update { $0 += 1 }; return pace.get() }
            let (state, chat, talk, _) = try windowed(root, "claude", services: services, catalog: oneModel, window: engine)
            state.attended = true
            state.onScreen = true
            func speed() -> StatusItem? { state.status(of: chat).first { $0.kind == .speed } }
            try await talk.send("Hi")
            check(await until { talk.turnBegan != nil && talk.transcript.openTurn?.items.isEmpty == false } && state.followEvery == .seconds(1) && speed() == nil, "\(words): a turn begins, and the bar is looked at every second")
            // Forty tokens a second for ten, in time of the check's own: the window looks once a second.
            let began = Date(), meter = talk.meter, turn = talk.transcript.openTurn?.id
            var shown: [String] = [], now = began
            for index in 1 ... 400 {
                now = began.addingTimeInterval(2 + Double(index) / 40)
                meter.take(.textDelta(id: "m", index % 2 == 0 ? " so" : " far"), turn: turn, at: now)
                guard index % 40 == 0 else { continue }
                if let says, index == 40 { pace.set([medium: says]) }
                await state.follow(at: now)
                shown.append((speed()?.live == true ? "" : "not ") + "now " + (speed()?.text ?? "nothing"))
            }
            let wanted = says != nil ? Array(repeating: "now 52 tok/s", count: 10)
                : (engine.kind == .ollama ? ["not now nothing"] : Array(repeating: "not now nothing", count: 4)) + Array(repeating: "now ≈ 40 tok/s", count: engine.kind == .ollama ? 9 : 6)
            check(shown == wanted, "\(words): \(says != nil ? "the engine's own figure and never the app's" : "the app's count, and one that should say it is waited for"): \(shown)")
            check(asked.get() == (engine.kind == .ollama ? 5 : 10), "\(words): an engine that never says is not asked every second: \(asked.get())")
            pace.set(engine.kind == .ollama ? nil : [:])
            meter.take(.usage(ChatUsage(input: 4000, output: 400)), turn: turn, at: now)
            meter.take(.turnEnded(.endTurn, usage: nil), turn: nil, at: now)
            await state.follow(at: now.addingTimeInterval(1))
            check(speed()?.text == "40 tok/s" && speed()?.live == false && speed()?.help == "Tokens generated a second, as Shellstar measured with the newest reply",
                  "\(words): the measured speed takes its place: \(speed()?.text ?? "-"), \(speed()?.help ?? "-")")
            // The window away, or the bar without its speed: nobody counts for nothing.
            state.onScreen = false
            for index in 1 ... 200 { meter.take(.textDelta(id: "n", " so"), turn: "u", at: now.addingTimeInterval(Double(index) / 40)) }
            await state.follow(at: now.addingTimeInterval(5))
            check(meter.counted == nil, "\(words): while nobody sees the window nothing is worked out")
        }
    }

    /// An engine that does not answer: said once and in the same words by the card, the row and the notification, and the
    /// engine's dot is not green beside it.
    @MainActor private static func silenceChecks(_ root: URL) async throws {
        let engine = "oMLX"
        check(TurnError.named(TurnError.connection, engine: engine) == "oMLX did not answer" && TurnError.cause(of: "oMLX did not answer") == .connection
              && TurnError.named("The model server had an error (502)", engine: "Ollama") == "Ollama had an error (502)"
              && TurnError.named(TurnError.memoryExceeded, engine: engine) == TurnError.memoryExceeded && TurnError.named(TurnError.connection, engine: nil) == TurnError.connection,
              "What stopped a turn names the engine, and keeps its cause")
        for (stop, problem) in [(ChatTurn.Stop.maxTokens, ChatProblem.cut), (.refusal, .refused), (.error("Prompt is too long: 140000 tokens > 131072 maximum"), .tooLarge(""))] {
            check(ChatRunState.ending(stop).1 == problem.title("Pi"), "The row and the card say it alike: \(ChatRunState.ending(stop).1 ?? "-")")
        }
        check(ChatProblem.of(.error("Prompt is too long for this Mac (prefill_memory_exceeded)"))?.title("Pi", engine: engine) == TurnError.memoryExceeded,
              "A prompt the memory guard refused is not one the model has no room for")

        // The engine answers the window until the chat's request fails.
        let known = oneModel, answer = Shared(known), asked = Shared(0), held = Shared(false)
        var notices: [ChatNotice] = []
        var services = inert
        services.health = { _ in answer.get().state }
        services.present = { _ in true }
        let (state, chat, talk, program) = try windowed(root, "pi", services: services, catalog: known, fetch: {
            asked.update { $0 += 1 }
            while held.get() { try? await Task.sleep(for: .milliseconds(2)) }
            return answer.get()
        }, notify: { notices.append($0) }, active: { false })
        func dot() -> ChatHeader.Facts { ChatHeader.Facts(state) }
        check(dot().engine == .running && dot().words == engine, "The engine runs, as far as the window knows")
        try await talk.send("Fix it")
        check(await until { talk.status == .working }, "The chat asks it")
        held.set(true)
        answer.set(Catalog(state: .offline, engine: engine))
        let before = asked.get()
        await program.say(.turnEnded(.error("Connection error: could not connect to 127.0.0.1:8000"), usage: nil))
        check(await until { chat.trouble != nil } && dot().engine == .waiting && state.doubted,
              "The turn failed for want of an answer: the engine is not called running any more, before it is asked again")
        check(await until { asked.get() == before + 1 }, "It is asked at once")
        held.set(false)
        check(await until { dot().engine == .trouble } && dot().words == "oMLX stopped" && !state.doubted, "It gives no answer to the window either: \(dot().words)")
        let title = ChatProblem.of(talk.turns.last?.stop)?.title("Pi", engine: chat.engine?.name)
        check(talk.endsInFailure, "The conversation ends in the card of it")
        check(title == "oMLX did not answer" && SidebarWords.line(chat) == title && notices.last?.body == title && notices.last?.subtitle == "Pi stopped",
              "The card, the row and the notification say it in the same words: \(title ?? "-"), \(SidebarWords.line(chat)), \(notices.last?.body ?? "-")")
        guard let failed = talk.turns.last, let problem = ChatProblem.of(failed.stop) else { return check(false, "The turn has its card") }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let size = CGSize(width: 640, height: 300)
        let card = LauncherWindow.make(root: ChatProblemCard(state: state, chat: chat, conversation: talk, turn: failed.id, problem: problem), size: size, minimum: size)
        defer { card.contentViewController = nil; card.close() }
        func ways() -> [String] {
            card.contentView?.layoutSubtreeIfNeeded()
            return elements(card).filter { $0.role == "AXButton" }.map(\.text).filter { ["Copy Error", "Check Setup…", "Try Again", "Start oMLX"].contains($0) }
        }
        check(await until { ways() == ["Copy Error", "Try Again", "Start oMLX"] }, "Its card offers to start the engine while it is stopped: \(ways())")
        check(await until { notices.last?.action == .startOMLX } && Set(notices.map(\.id)) == [chat.id] && notices.filter(\.sound).count == 1,
              "One notification, which offers to start the engine once it is known to have stopped")
        state.watchChats()
        for _ in 0 ..< ChatWatch.patience + 1 { await state.watch.round(now: Date().addingTimeInterval(120)) }
        check(state.watch.misses[state.engine.identity] ?? 0 >= ChatWatch.patience && Set(notices.map(\.id)) == [chat.id],
              "The watch over the engine does not say it a second time")
        let resting = OpenChat.still(folder: root.path, model: medium, phase: .running, engine: state.engine)
        state.terminals.add(resting)
        await state.watch.round(now: Date().addingTimeInterval(240))
        check(notices.last?.id == ChatWatch.Trouble.server(state.engine.identity).id, "With another chat on it that nobody told of it, it does")

        // Back again, and one that takes too long.
        answer.set(known)
        await state.refresh()
        check(dot().engine == .running, "It answers again, and is called running")
        check(await until { ways() == ["Copy Error", "Check Setup…", "Try Again"] }, "The card has nothing to start then, and offers to look into it: \(ways())")
        answer.set(Catalog(state: .timeout, engine: engine))
        try await talk.send("Again")
        check(await until { talk.status == .working }, "Asked again")
        await program.say(.turnEnded(.error("Connection error."), usage: nil))
        check(await until { dot().engine == .trouble } && dot().words == "oMLX not answering", "One that takes too long to answer the window as well is not called running: \(dot().words)")
        answer.set(known)
        await state.refresh()
        check(dot().engine == .running && !state.doubted, "Until it answers")
        for each in state.terminals.chats { state.terminals.close(each) }
    }

    /// A turn that stopped for want of memory has the same ways on over a terminal and in the Chat view: a shorter
    /// conversation, other models' memory, and another model.
    @MainActor private static func memoryChecks(_ root: URL) async throws {
        var catalog = oneModel
        catalog.models.append(Model(id: large, alias: "", loaded: true, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false))
        let (state, chat, talk, program) = try windowed(root, "claude", catalog: catalog)
        // Two chats of a harness in one folder, which both know their conversation, the Chat view's from the harness's start.
        let words = "Prefill memory guard: the prompt needs 21.4 GB, 9.8 GB are free", name = "3c2d1e0f-4a5b-4c6d-8e7f-8091a2b3c4d5"
        let typed = OpenChat.still(folder: chat.folder, model: medium, phase: .running, trouble: .stopped(TurnError.memoryExceeded), engine: state.engine, session: name)
        state.terminals.add(typed)
        try await talk.send("Fix it")
        check(await until { talk.status == .working }, "The chat asks")
        await program.say(.turnEnded(.error(words), usage: nil))
        check(await until { chat.trouble != nil }, "And stops for want of memory")
        guard let failed = talk.turns.last, let problem = ChatProblem.of(failed.stop) else { return check(false, "The turn has its card") }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        func buttons(_ view: some View, _ width: CGFloat) -> [(text: String, frame: CGRect)] {
            let size = CGSize(width: width, height: 300)
            let window = LauncherWindow.make(root: view.frame(width: width), size: size, minimum: size)
            defer { window.contentViewController = nil; window.close() }
            window.contentView?.layoutSubtreeIfNeeded()
            return elements(window).filter { $0.role == "AXButton" && !["", "Dismiss"].contains($0.text) }.map { ($0.text, $0.frame) }
        }
        let card = { ChatProblemCard(state: state, chat: chat, conversation: talk, turn: failed.id, problem: problem) }
        let ways = ["Compact", "Unload Other Models…", "Resume with Another Model…"]
        let bar = buttons(ChatStopBar(state: state, chat: typed, trouble: .stopped(TurnError.memoryExceeded)), 1100).map(\.text)
        check(bar.filter(ways.contains) == ways, "Over a terminal the bar has all three: \(bar)")
        let wide = buttons(card(), 760)
        check(wide.map(\.text) == ["Copy Error"] + ways + ["Edit", "Try Again"] && Set(wide.map { $0.frame.midY.rounded() }).count == 1, "In the Chat view the card has them, in a row: \(wide.map(\.text))")
        // Beside an open pane the card is this narrow: three rows with Edit, which a message has that nothing came of, and nothing past its edges.
        let narrow = buttons(card(), 366)
        check(Set(narrow.map(\.text)) == Set(wide.map(\.text)) && Set(narrow.map { $0.frame.midY.rounded() }).count == 3
              && (narrow.map(\.frame.maxX).max() ?? .infinity) - (narrow.map(\.frame.minX).min() ?? 0) <= 366 - 24, "Beside a pane in three rows, within it: \(narrow)")
        for each in state.terminals.chats { state.terminals.close(each) }
    }

    /// A chat on another engine than the window's: the bar's engine menu is that engine's, says how it is as far as the
    /// watch knows, and starts it.
    @MainActor private static func otherEngineChecks(_ root: URL) async throws {
        // Start runs the engine's own tool: a stand-in that notes that it ran, waits to be let go, and fails when told to.
        let note = root.appendingPathComponent("other-started").path, go = root.appendingPathComponent("other-go").path
        let fails = root.appendingPathComponent("other-fails").path, tool = root.appendingPathComponent("other-cli").path
        try "#!/bin/sh\necho \"$@\" >> '\(note)'\nwhile [ ! -e '\(go)' ]; do sleep 0.01; done\n[ ! -e '\(fails)' ]\n".write(toFile: tool, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
        let window = FakeEngine(kind: .ollama, capabilities: [.details, .start], answer: { _ in Catalog(state: .ready) })
        let runs = FakeEngine(kind: .omlx, capabilities: [.details, .start], runner: [tool], answer: { _ in Catalog(state: .ready) })
        var known = oneModel
        known.engine = window.name
        let answer = Shared(Catalog.State.ready), held = Shared(false)
        var services = inert
        services.present = { _ in true }
        services.health = { engine in
            while held.get() { try? await Task.sleep(for: .milliseconds(2)) }
            return engine.identity == runs.identity ? answer.get() : .ready
        }
        let (state, chat, talk, program) = try windowed(root, "pi", services: services, catalog: known, window: window, runs: runs, lists: { engine, _ in
            Catalog(state: engine.identity == runs.identity ? answer.get() : .ready, engine: engine.name)
        })
        func facts() -> ChatHeader.Facts { ChatHeader.Facts(state, of: chat) }
        func says() -> String { "\(facts().words), \(facts().engine), \(EngineStatusMenu.state(facts()))" }
        check(facts().name == "oMLX" && facts().engine == .unknown && state.engine.name == "Ollama" && EngineStatusMenu.state(facts()) == "Not asked yet",
              "The menu is the chat's engine's, which is not called running before anything has asked it: \(says())")
        state.watchChats()
        await state.watch.round()
        check(facts().engine == .running && EngineStatusMenu.state(facts()) == "Running" && facts().action == nil, "The watch has asked it: \(says())")

        // As drawn, the first item of the bar names it, and not the window's.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let size = CGSize(width: 700, height: 60)
        let bar = LauncherWindow.make(root: ChatStatusLine(state: state, chat: chat), size: size, minimum: size)
        defer { bar.contentViewController = nil; bar.close() }
        func lead() -> String {
            bar.contentView?.layoutSubtreeIfNeeded()
            return elements(bar).first { $0.role == "AXMenuButton" }?.value ?? "-"
        }
        check(await until { lead() == "oMLX" }, "The bar names the engine the chat runs on: \(lead())")

        // Its request goes unanswered.
        try await talk.send("Fix it")
        check(await until { talk.status == .working }, "The chat asks it")
        held.set(true)
        answer.set(.offline)
        await program.say(.turnEnded(.error("Connection error: could not connect to 127.0.0.1:8000"), usage: nil))
        check(await until { chat.trouble != nil && facts().engine == .unknown }, "The turn failed for want of an answer: it is not called running any more: \(says())")
        held.set(false)
        check(await until { facts().words == "oMLX stopped" } && facts().action == .start && ChatHeader.Facts(state).engine == .running,
              "It is asked at once, and has stopped, while the window's runs: \(says())")
        check(await until { lead() == "oMLX stopped" }, "The bar says so: \(lead())")

        // Start is the chat's engine's.
        func started() -> Int { (try? String(contentsOfFile: note, encoding: .utf8))?.split(separator: "\n").count ?? 0 }
        // The model's panel looked at it, and asks again only in half a minute.
        func panel() -> Catalog.State { state.catalog(of: runs, for: "pi").state }
        await state.list(runs, for: "pi")
        check(panel() == .offline, "The panel has it stopped: \(panel())")
        state.startServer(of: chat)
        check(facts().engine == .waiting && !state.starting && EngineStatusMenu.state(facts()) == "Starting…", "Start starts it, and not the window's: \(says())")
        check(await until { started() == 1 }, "Its own tool ran")
        answer.set(.ready)
        fm.createFile(atPath: go, contents: nil)
        check(await until { facts().engine == .running } && state.notice.isEmpty, "Once started it is asked, and runs: \(says())")
        check(panel() == .ready, "and its panel has what it lists by the time it says so, with no round between: \(panel())")
        answer.set(.offline)
        fm.createFile(atPath: fails, contents: nil)
        state.startServer(of: chat)
        check(await until { facts().words == "oMLX stopped" && !state.notice.isEmpty } && started() == 2 && state.notice == "Start oMLX in Applications, then retry.",
              "One that does not start says so in the window: \(state.notice)")
        for (state_, words) in [(Catalog.State.timeout, "oMLX not answering"), (.auth, "Check the oMLX API key")] {
            answer.set(state_)
            await state.watch.round(now: Date().addingTimeInterval(120))
            check(facts().words == words && facts().action == .reload, "Anything else wrong is its own: \(says())")
        }
        let own = OpenChat.still(folder: root.path, model: medium, phase: .running, engine: state.engine)
        check(ChatHeader.Facts(state, of: own) == ChatHeader.Facts(state) && ChatHeader.Facts(state, of: own).name == "Ollama", "A chat on the window's engine has the window's")
        for each in state.terminals.chats { state.terminals.close(each) }
    }

    /// The models to choose from in a chat are its own engine's, on each engine with the window on another: never the
    /// window's, also not while that engine has not answered. The card of a failure acts on that engine as well.
    @MainActor private static func otherListChecks(_ root: URL) async throws {
        func model(_ id: String, sees: Bool? = nil, loaded: Bool = false) -> Model {
            Model(id: id, alias: "", loaded: loaded, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, traits: ModelTraits(vision: sees))
        }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        // Every engine has the chat's model, and one of its own. Only the window's says that the shared one sees nothing.
        let kinds: [EngineKind] = [.omlx, .ollama, .endpoint]
        for (index, kind) in kinds.enumerated() {
            let set = kinds[(index + 1) % kinds.count], held = Shared(true), silent = Shared(false), asked = Shared(0)
            func made(_ kind: EngineKind, sees: Bool) -> FakeEngine {
                let models = [model(medium, sees: sees, loaded: true), model("only-\(kind.rawValue)", loaded: true)]
                return FakeEngine(kind: kind, capabilities: kind == .endpoint ? [.details] : [.details, .loadUnload, .start], runner: ["/usr/bin/true"],
                                  answer: { _ in Catalog(state: .ready, models: models) })
            }
            let runs = made(kind, sees: true), window = made(set, sees: false), name = runs.name
            var services = inert
            services.present = { _ in true }
            services.health = { $0.identity == runs.identity && silent.get() ? .offline : .ready }
            let (state, chat, talk, program) = try windowed(root, "pi", services: services, catalog: await window.catalog(for: "pi"), window: window, runs: runs, lists: { engine, tool in
                guard engine.identity == runs.identity else { return await engine.catalog(for: tool) }
                asked.update { $0 += 1 }
                while held.get() { try? await Task.sleep(for: .milliseconds(2)) }
                return silent.get() ? Catalog(state: .offline, engine: engine.name) : await engine.catalog(for: tool)
            })
            func listed() -> [String] { ChatModelMenu.models(state, chat).map(\.id) }
            func unlisted() -> String { ChatModelMenu.unlisted(state, chat, ChatModelMenu.models(state, chat)) ?? "-" }
            func sees() -> Bool? { state.profile(of: chat).vision.value }

            // The composer's menu asks for the list as it shows. The panel of /model says the same.
            let size = CGSize(width: 640, height: 420)
            let menu = LauncherWindow.make(root: ChatChoices(state: state, chat: chat, conversation: talk), size: size, minimum: size)
            let drawn = LauncherWindow.make(root: ChatModelPanel(state: state, chat: chat, conversation: talk, close: {}), size: size, minimum: size)
            defer { for each in [menu, drawn] { each.contentViewController = nil; each.close() } }
            func panel() -> String {
                drawn.contentView?.layoutSubtreeIfNeeded()
                return elements(drawn).map(\.text).joined(separator: "|")
            }
            check(await until { asked.get() == 1 } && listed().isEmpty && unlisted() == "Asking \(name) for its models…" && sees() == nil,
                  "\(name), window on \(window.name): until it answers there is nothing of the window's to choose, and it says that it asks: \(listed()), \(unlisted())")
            let asking = panel()
            check(asking.contains(medium) && asking.contains("Asking \(name)") && !asking.contains("only-") && !asking.contains(window.name),
                  "\(name): the panel has the chat's own model and says the same: \(asking)")
            held.set(false)
            check(await until { listed() == [medium, "only-\(kind.rawValue)"] } && unlisted() == "-", "\(name): once it has answered, its own models: \(listed())")
            check(await until { panel().contains("only-\(kind.rawValue)") } && !panel().contains("only-\(set.rawValue)") && !panel().contains("Asking"), "\(name): in the panel too: \(panel())")
            check(sees() == true && state.capabilities(of: chat).images, "\(name): what its model can do is what its own engine says")
            check(state.catalog.models.map(\.id) == [medium, "only-\(set.rawValue)"], "\(name): the window's list is as it was")
            check(ChatHeader.Facts(state, of: chat).engine == .running, "\(name): its answer says that it runs")
            check(state.others(of: chat).isEmpty, "\(name): the window's other models are not offered for unloading, which would free it no memory")
            let before = asked.get()
            state.reload(of: chat)
            check(await until { asked.get() > before }, "\(name): Reload asks it")

            // It stops: the menu says so in the status bar's words, and the card starts it and checks it.
            silent.set(true)
            try await talk.send("Fix it")
            check(await until { talk.status == .working }, "\(name): asked")
            await program.say(.turnEnded(.error("Connection error."), usage: nil))
            let stopped = kind == .endpoint ? "\(name) offline" : "\(name) stopped"
            check(await until { ChatHeader.Facts(state, of: chat).words == stopped && unlisted() == stopped } && listed().isEmpty && ChatHeader.Facts(state).engine == .running,
                  "\(name): gone, the menu says it as the bar does: \(unlisted())")
            guard let failed = talk.turns.last, let problem = ChatProblem.of(failed.stop) else { return check(false, "The turn has its card") }
            let card = LauncherWindow.make(root: ChatProblemCard(state: state, chat: chat, conversation: talk, turn: failed.id, problem: problem), size: size, minimum: size)
            defer { card.contentViewController = nil; card.close() }
            func button(_ text: String) -> Element? {
                card.contentView?.layoutSubtreeIfNeeded()
                return elements(card).first { $0.role == "AXButton" && $0.text == text }
            }
            if kind != .endpoint {
                check(await until { button("Start \(name)") != nil } && button("Check Setup…") == nil && button("Start \(window.name)") == nil, "\(name): the card starts the chat's engine")
            }
            var checked: [CheckedChat?] = []
            state.openCheckSetup = { _, _, chat in checked.append(chat) }
            silent.set(false)
            if kind == .omlx {
                // The others' tools run in the person's shell, which no check starts.
                check(button("Start \(name)")?.press() == true && state.startingElsewhere == [runs.identity] && !state.starting, "\(name): pressed, it is the one that starts")
            } else {
                state.reload(of: chat)
            }
            check(await until { ChatHeader.Facts(state, of: chat).engine == .running && button("Check Setup…") != nil && listed().count == 2 }, "\(name): it runs again, and its models are back: \(listed())")
            check(button("Check Setup…")?.press() == true && checked.count == 1 && checked[0]?.engine.identity == runs.identity && checked[0]?.model == medium,
                  "\(name): Check Setup is asked to check what the chat runs on")
            check(state.checked(OpenChat.still(folder: chat.folder, model: medium, phase: .running, engine: state.engine)) == nil, "\(name): for a chat on its project's engine it checks the project, as ever")
            for each in state.terminals.chats { state.terminals.close(each) }
        }
    }

    /// Every ink reads on every ground it stands on.
    @MainActor private static func inkChecks() {
        /// A colour as it is drawn in an appearance, over another where it lets some of it through.
        func drawn(_ colour: NSColor, _ name: NSAppearance.Name, over ground: [CGFloat] = [1, 1, 1]) -> [CGFloat] {
            var parts: [CGFloat] = ground
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                guard let plain = colour.usingColorSpace(.sRGB) else { return }
                let own = [plain.redComponent, plain.greenComponent, plain.blueComponent], alpha = plain.alphaComponent
                parts = zip(own, ground).map { $0 * alpha + $1 * (1 - alpha) }
            }
            return parts
        }
        func contrast(_ one: [CGFloat], _ other: [CGFloat]) -> CGFloat {
            func light(_ parts: [CGFloat]) -> CGFloat {
                zip(parts, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + ($1.0 <= 0.04045 ? $1.0 / 12.92 : pow(($1.0 + 0.055) / 1.055, 2.4)) * $1.1 }
            }
            let levels = [light(one), light(other)].sorted()
            return (levels[1] + 0.05) / (levels[0] + 0.05)
        }
        let inks: [(String, NSColor)] = [("secondary", ChatInk.secondaryColor), ("warning", ChatInk.warningColor), ("critical", ChatInk.criticalColor)]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            // On Paper's warm page and what stands on it they are the same, and so they read there too, with the red and the green of diffs.
            for reading in [ChatReading.plain, .paper] {
                let page = drawn(ChatColumn.page.on(reading), name)
                let grounds: [(String, NSColor)] = [("page", ChatColumn.page.on(reading)), ("well", ChatColumn.wellColor), ("card", ChatColumn.card.on(reading)), ("inset", ChatColumn.inset.on(reading)),
                                                    ("card that asks", NSColor(ChatColumn.askingGround)), ("popover", ChatLift.ground.on(reading))]
                let weak = (inks + [("added", ChatColumn.addedColor), ("removed", ChatColumn.removedColor), ("chosen", ChatInk.chosenColor)]).flatMap { ink in
                    grounds.compactMap { ground -> String? in
                        let under = drawn(ground.1, name, over: page)
                        let ratio = contrast(drawn(ink.1, name, over: under), under)
                        return ratio < 4.5 ? "\(ink.0) on \(ground.0) \(ratio)" : nil
                    }
                }
                check(weak.isEmpty, "The grey, the warning colour, the blue, the red and the green read on every ground in \(name == .aqua ? "light" : "dark"), \(reading.name)"
                      + (weak.isEmpty ? "" : ": \(weak)"))
                // In a diff, on their own grounds over the inset, and what is said there.
                let inset = drawn(ChatColumn.inset.on(reading), name, over: page)
                let lines = [(ChatColumn.addedColor, ChatColumn.addedGroundColor), (ChatColumn.removedColor, ChatColumn.removedGroundColor), (.labelColor, ChatColumn.addedGroundColor), (.labelColor, ChatColumn.removedGroundColor)].map { ink, ground in
                    let under = drawn(ground, name, over: inset)
                    return contrast(drawn(ink, name, over: under), under)
                }
                let bubble = drawn(ChatColumn.bubble.on(reading), name, over: page), said = contrast(drawn(.labelColor, name, over: bubble), bubble)
                check(lines.allSatisfy { $0 >= 4.5 } && said >= 7, "So do a diff's lines on their red and green, and what a person says, \(reading.name): \(lines), \(said)")
                // Code's colours are as strong on the warm ground as on the usual one, or nearly.
                let usual = drawn(ChatColumn.inset.usual, name, over: drawn(ChatColumn.page.usual, name))
                let faint = ChatSyntax.inks.compactMap { kind, colour -> String? in
                    let was = contrast(drawn(colour, name, over: usual), usual), now = contrast(drawn(colour, name, over: inset), inset)
                    return now >= 4.5 || now >= was * 0.9 ? nil : "\(kind) \(now), was \(was)"
                }
                check(faint.isEmpty, "And code's colours, \(reading.name): \(faint)")
            }
            func ratio(_ ink: NSColor) -> CGFloat {
                let page = drawn(.textBackgroundColor, name)
                return contrast(drawn(ink, name, over: page), page)
            }
            let plain = inks.map { ratio($0.1) }
            ChatColumn.strong = true
            let strong = inks.map { ratio($0.1) }
            ChatColumn.strong = false
            check(zip(plain, strong).allSatisfy { $1 > $0 + 1 && $1 >= 7 }, "Increase Contrast makes each of them stronger: \(plain) \(strong)")
        }
    }
}
