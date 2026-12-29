// The main checks, part 9: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    // MARK: - The watch over running chats, and what helps a chat that stopped
    //
    // A stand-in for oMLX answers or does not, and the words of macOS about memory are handed in. No request reaches a
    // real server, and the watch does not listen to this Mac's memory.

    static func watching(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("watch"), site = root.appendingPathComponent("site")
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let server = FakeServer(result)
        let health = Shared(Catalog.State.ready), asked = Shared(0), level = Shared(MemoryPressure.normal), fetched = Shared(0)
        var services = server.services(inert)
        services.health = { _ in asked.update { $0 += 1 }; return health.get() }
        services.pressure = { level.get() }
        let window = PickerState(store: Store(root.appendingPathComponent("config")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in fetched.update { $0 += 1 }; return server.fetch() }, services: services)
        window.catalog = result
        var notices: [ChatNotice] = [], withdrawn: [UUID] = []
        let looking = Shared(false)
        window.terminals.effects = ChatEffects(active: { looking.get() }, bounce: {}, badge: { _ in }, bell: { _ in },
                                               notify: { notices.append($0) }, withdraw: { withdrawn.append($0) })
        let omlx = window.engine, engine = omlx.identity
        let watch = window.watch, offline = ChatWatch.Trouble.server(engine).id, memory = ChatWatch.Trouble.memory.id

        // MARK: While chats run, and only then

        window.watchChats()
        check(!watch.running && !window.watchWanted, "With no chat open nothing is watched")
        let ended = OpenChat.still(folder: site.path, model: large, phase: .ended(0), engine: omlx)
        let updating = OpenChat.still(folder: site.path, model: "", mode: .update, phase: .running)
        window.terminals.add(ended)
        window.terminals.add(updating)
        try await Task.sleep(for: .milliseconds(50))
        check(!watch.running && !window.watchWanted, "Nor while the only chats have ended or run a harness's update, which need no model")
        let chat = OpenChat.still(folder: site.path, model: large, phase: .running, engine: omlx)
        window.terminals.add(chat)
        check(await until { watch.running } && asked.get() == 0 && notices.isEmpty, "A chat that runs starts the watch, which asks nothing at once")
        check(window.watchedEngines.map(\.identity) == [engine] && ChatWatch.Trouble.server(engine).id == offline
              && ChatWatch.Trouble.server("ollama http://127.0.0.1:11434").id != offline && offline != memory,
              "It watches the engine the chat started on, under a notification of that engine's own")

        // MARK: oMLX that stops answering

        await watch.round()
        check(asked.get() == 1 && watch.requests == 1 && watch.misses[engine] == 0 && watch.found[engine] == .ready && notices.isEmpty,
              "A round asks oMLX once whether it answers")
        health.set(.offline)
        await watch.round()
        check(asked.get() == 2 && watch.misses[engine] == 1 && notices.isEmpty, "One round without an answer tells nobody: a server can be busy for a moment")
        await watch.round()
        check(notices.count == 1 && notices[0].id == offline && notices[0].project == "oMLX stopped responding"
              && notices[0].body == "The chat in site gets no reply until it answers again." && notices[0].subtitle.isEmpty
              && notices[0].sound && notices[0].action == .startOMLX && notices[0].action?.title == "Start oMLX",
              "The second in a row tells the person, with a sound, and offers to start oMLX, whose tool is there")
        await watch.round()
        await watch.round()
        check(notices.count == 1 && watch.misses[engine] == 4, "Once told, more rounds without an answer say nothing new")
        health.set(.ready)
        await watch.round()
        check(notices.count == 1 && withdrawn == [offline] && watch.misses[engine] == 0, "Once oMLX answers again its notification goes, and nothing is said about that")
        health.set(.timeout)
        await watch.round()
        await watch.round()
        check(notices.count == 2 && notices[1].id == offline && notices[1].action == nil,
              "A server that is there and does not answer in time is told as well. Starting it is offered only when nothing listens")
        health.set(.ready)
        await watch.round()
        check(withdrawn == [offline, offline], "And taken back once it answers")

        // The window's own answers, while it asks oMLX itself.
        let before = asked.get()
        window.apply(result)
        await watch.round()
        check(asked.get() == before && watch.found[engine] == .ready, "While the window has an answer of the round, the watch takes it and asks nothing")
        window.apply(Catalog(state: .timeout))
        await watch.round()
        check(asked.get() == before && watch.misses[engine] == 0 && window.catalog.state == .ready,
              "A timeout that the window takes for a busy server is an answer for the watch too")
        window.apply(Catalog(state: .offline))
        await watch.round()
        window.apply(Catalog(state: .offline))
        await watch.round()
        check(asked.get() == before && notices.count == 3 && notices[2].id == offline, "Two rounds in which the window heard nothing tell the person, without a request of the watch's own")
        window.apply(result)
        await watch.round(now: Date().addingTimeInterval(ChatWatch.every + 1))
        check(asked.get() == before + 1 && withdrawn.count == 3, "An answer older than a round is not taken: the watch asks for itself")

        // Nobody to tell: the person looks at the window, or has switched notifications off. The window's answers are
        // left out of it: as if it asked nothing meanwhile.
        watch.heard = [:]
        health.set(.offline)
        looking.set(true)
        await watch.round()
        await watch.round()
        check(notices.count == 3 && watch.misses[engine] == 2 && watch.told.isEmpty, "Nothing is notified while the person looks at the window, which says so itself")
        looking.set(false)
        await watch.round()
        check(notices.count == 4 && watch.told == [.server(engine)], "Once they look away the next round tells them")
        health.set(.ready)
        await watch.round()
        window.setNotifications(false)
        await window.settled()
        health.set(.offline)
        for _ in 0 ..< 3 { await watch.round() }
        check(notices.count == 4 && watch.told.isEmpty, "With notifications switched off nothing is notified")
        window.setNotifications(true)
        await window.settled()
        health.set(.ready)
        await watch.round()

        // MARK: Memory

        let stillAsked = fetched.get()
        await watch.felt(.warning)
        check(notices.count == 4 && watch.pressure == .warning, "High memory pressure is the Mac's own business: macOS still makes room")
        // As if the window had been closed a while: its list of models is old.
        watch.heard = [:]
        await watch.felt(.critical)
        check(notices.count == 5 && notices[4].id == memory && notices[4].project == "Memory is critical"
              && notices[4].body == "\(large) is loaded for your chat in site. Unloading \(medium) frees memory." && fetched.get() == stillAsked + 1,
              "Critical pressure tells the person which model is loaded for the chat, and which other one to unload, as oMLX lists them now")
        await watch.felt(.critical)
        await watch.round()
        check(notices.count == 5, "It is told once for as long as it lasts")
        await watch.felt(.normal)
        check(withdrawn.last == memory && watch.told.isEmpty, "Back to normal, the notification goes")
        looking.set(true)
        await watch.felt(.critical)
        check(notices.count == 5, "Critical while the person looks at the window is not notified")
        looking.set(false)
        await watch.round()
        check(notices.count == 6 && notices[5].id == memory, "If it lasts, the next round tells them once they look away")
        let other = OpenChat.still(folder: root.path, model: medium, tool: "codex", phase: .running, engine: omlx)
        window.terminals.add(other)
        check(window.memoryWords() == "\(large) and \(medium) are loaded for your 2 chats. No other model is loaded: quitting apps you do not need frees memory."
              && window.serverWords(engine) == "2 chats get no reply until it answers again.",
              "With two chats on the two loaded models, there is nothing to unload: what else frees memory is said")


        // MARK: When the last chat goes

        window.terminals.close(other)
        window.terminals.close(chat)
        check(await until { !watch.running } && withdrawn.last == memory && watch.told.isEmpty && watch.misses.isEmpty,
              "With no chat running the watch stops, and what it said goes with it")
        let quiet = asked.get()
        await watch.round()
        await watch.felt(.critical)
        check(asked.get() == quiet && notices.count == 6, "A watch that has stopped asks and tells nothing")
        level.set(.critical)
        let again = OpenChat.still(folder: site.path, model: large, phase: .running, engine: omlx)
        window.terminals.add(again)
        check(await until { notices.count == 7 } && notices[6].id == memory, "A Mac that is short of memory already when a chat starts is told at once")
        window.terminals.close(again)
        level.set(.normal)
        check(await until { !watch.running }, "And the watch stops again")

        // MARK: Chats on other engines

        // Each engine is watched for its own chats, whichever project the window shows. An engine the app can start
        // offers it; a custom endpoint, which it cannot, does not.
        let answers = Shared([String: Catalog.State]())
        services.health = { engine in asked.update { $0 += 1 }; return answers.get()[engine.identity] ?? health.get() }
        let split = PickerState(store: Store(root.appendingPathComponent("split")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in server.fetch() }, services: services)
        split.terminals.effects = window.terminals.effects
        split.watchChats()
        let ollama = FakeEngine(kind: .ollama, capabilities: [.details, .loadUnload, .start], answer: { _ in result })
        let endpoint = FakeEngine(kind: .endpoint, capabilities: [.details], answer: { _ in result })
        let onOMLX = OpenChat.still(folder: site.path, model: large, phase: .running, engine: split.engine)
        let onOllama = [OpenChat.still(folder: root.path, model: "qwen3:8b", tool: "codex", phase: .running, engine: ollama),
                        OpenChat.still(folder: other.folder, model: "qwen3:8b", tool: "pi", phase: .running, engine: ollama)]
        let onEndpoint = OpenChat.still(folder: site.path, model: "remote", tool: "opencode", phase: .running, engine: endpoint)
        for chat in [onOMLX, onEndpoint] + onOllama { split.terminals.add(chat) }
        let splitWatch = split.watch
        check(await until { splitWatch.running } && split.watchedEngines.map(\.identity) == [engine, endpoint.identity, ollama.identity],
              "Every engine that a running chat is on is watched, once")
        health.set(.ready)
        answers.set([ollama.identity: .offline, endpoint.identity: .offline])
        let seen = notices.count, asking = asked.get()
        await splitWatch.round()
        await splitWatch.round()
        let told = notices[seen...]
        check(asked.get() == asking + 6 && told.count == 2 && splitWatch.misses[engine] == 0 && splitWatch.found[engine] == .ready
              && !told.contains { $0.id == ChatWatch.Trouble.server(engine).id },
              "Each engine is asked in each round, and the one that answers says nothing")
        let ollamaWord = told.first { $0.id == ChatWatch.Trouble.server(ollama.identity).id }
        let endpointWord = told.first { $0.id == ChatWatch.Trouble.server(endpoint.identity).id }
        check(ollamaWord?.project == "Ollama stopped responding" && ollamaWord?.body == "2 chats get no reply until it answers again."
              && ollamaWord?.action == .startOllama && ollamaWord?.action?.title == "Start Ollama" && ollamaWord?.action?.engine == .ollama,
              "An engine that stopped is told with its own name and its own chats, and Start where the app can start it")
        check(endpointWord?.project == "\(EngineKind.endpoint.name) stopped responding" && endpointWord?.body == "The chat in site gets no reply until it answers again."
              && endpointWord?.action == nil, "An engine that the app cannot start offers no Start")
        split.terminals.close(onEndpoint)
        check(await until { !splitWatch.told.contains(.server(endpoint.identity)) } && splitWatch.misses[endpoint.identity] == nil
              && withdrawn.last == ChatWatch.Trouble.server(endpoint.identity).id,
              "When the last chat on an engine ends, what was said of it is taken back and its count goes")
        for chat in onOllama { split.terminals.close(chat) }
        split.terminals.close(onOMLX)
        check(await until { !splitWatch.running } && splitWatch.told.isEmpty, "And with no chat left the watch stops")
        check(NoticeAction.start(.omlx) == .startOMLX && NoticeAction.start(.ollama) == .startOllama && NoticeAction.start(.endpoint) == nil
              && NoticeAction.allCases.allSatisfy { NoticeAction.start($0.engine) == $0 },
              "A notification can start oMLX or Ollama, the engines the app knows how to start")
        // macOS's own word about memory, listened for while a watch runs and let go of after. No event is sent.
        let listening = ChatWatch(ask: { _ in .ready }, level: { .normal }, listens: true)
        listening.run(true)
        check(listening.running, "A watch that listens to macOS starts")
        listening.run(false)
        check(!listening.running, "And stops")
        check(ChatWatch.every >= 30 && ChatWatch.every <= 60 && ChatWatch.leeway > 0 && ChatWatch.patience == 2
              && Catalog.answered(.ready) && Catalog.answered(.auth) && Catalog.answered(.loading) && !Catalog.answered(.offline) && !Catalog.answered(.timeout),
              "A round is half a minute to a minute, macOS may move it, and only silence counts against oMLX")
        check(await Catalog.health() == .offline, "The watch's own request goes where the settings say: in the checks, a port nothing listens on")

        // MARK: What helps a chat that stopped

        let stopped = ChatCall.stopped(TurnError.memoryExceeded)
        func still(_ tool: String, _ phase: OpenChat.Phase = .running, _ trouble: ChatCall? = stopped) -> OpenChat {
            OpenChat.still(folder: site.path, model: large, tool: tool, phase: phase, trouble: trouble)
        }
        check(Harness.known.filter { !$0.compact.isEmpty }.map(\.id) == ["claude", "codex", "opencode", "pi", "qwen", "omp", "goose"]
              && ["claude", "codex", "opencode", "pi", "omp", "goose"].allSatisfy { Harness.named($0).compact == "/compact" } && Harness.named("qwen").compact == "/compress",
              "Claude Code, Codex, OpenCode, Pi, Oh My Pi and Goose compact with /compact, and Qwen Code with /compress, as their own sources say")
        check(["claude", "codex", "opencode", "pi", "qwen", "omp", "goose"].allSatisfy { still($0).compacts }
              && !["openclaw", "hermes", "vibe", "copilot", "newcomer"].contains { still($0).compacts },
              "Compact is offered for those. A harness whose command is not known for certain is left out")
        check(!still("claude", .ended(1)).compacts && !still("claude", .running, nil).compacts && !still("claude", .ended(1)).compact(),
              "Only while the program runs after a turn that stopped: not after it quit, and not while nothing has stopped")
        check(TurnError.cause(of: TurnError.memoryExceeded) == .memory && TurnError.cause(of: TurnError.memoryAborted) == .memory
              && TurnError.cause(of: TurnError.connection) == .connection && TurnError.cause(of: TurnError.timedOut) == .server
              && TurnError.cause(of: "Internal server error (500)") == .server && TurnError.cause(of: "") == .server,
              "What a stop's reason says went wrong: memory, the connection, or the server")
        check(ChatStopBar.advice(.memory, compacting: true, freeing: true) == "Unload other models to free memory, compact the conversation, or go on with a smaller model."
              && ChatStopBar.advice(.memory, compacting: true, freeing: false) == "Compact the conversation, or go on with a model that needs less memory."
              && ChatStopBar.advice(.server, compacting: false, freeing: false) == "Send the prompt again, or go on with another model."
              && ChatStopBar.advice(.connection, engine: "Ollama", compacting: true, freeing: false) == "Send the prompt again once it runs.",
              "The line under the reason says what the buttons beside it do")
        // Chats whose harness said which conversation they are, as it does soon after it starts.
        func known(_ phase: OpenChat.Phase, _ trouble: ChatCall? = nil) -> OpenChat {
            OpenChat.still(folder: site.path, model: large, phase: phase, trouble: trouble, session: "2b1c0d9e-3f4a-4b5c-8d6e-7f8091a2b3c4")
        }
        check(window.resumesElsewhere(known(.running, stopped)) && window.resumesElsewhere(known(.ended(1))) && !window.resumesElsewhere(known(.ended(0)))
              && !window.resumesElsewhere(known(.running))
              && !window.resumesElsewhere(OpenChat.still(folder: site.path, model: "", mode: .update, phase: .ended(1))),
              "Resume with Another Model is offered over a turn that stopped and under a run that ended by itself, and not after a good end or an update")
        let unnamed = still("claude")
        check(!window.terminals.beside(unnamed).isEmpty && !window.resumesElsewhere(unnamed),
              "One that has not said which conversation it is, beside another of its harness, could go on with that one's: it is not offered there")

        // MARK: Unload Other Models

        var three = result
        three.mark("Qwen4-35B-A3B-Dflash2", loaded: true)
        server.catalog.withLock { $0 = three }
        window.catalog = three
        let mine = OpenChat.still(folder: site.path, model: large, phase: .running, trouble: stopped)
        let theirs = OpenChat.still(folder: root.path, model: medium, tool: "codex", phase: .running)
        window.terminals.add(mine)
        window.terminals.add(theirs)
        check(window.own(mine) == [large] && window.own(theirs) == [medium] && window.others(of: mine) == [medium, "Qwen4-35B-A3B-Dflash2"],
              "The others are the loaded models a chat does not run on, in oMLX's order")
        window.requestUnloadOthers(mine)
        guard let request = window.unloadOthersRequest else { fatalError("FAILED: Unload Other Models asks first") }
        check(request.models == [medium, "Qwen4-35B-A3B-Dflash2"] && request.kept == [large] && request.shared == [medium]
              && request.title == "Unload 2 other models?"
              && request.message == "\(medium) and Qwen4-35B-A3B-Dflash2 leave oMLX's memory, and a reply one of them is giving stops. "
                + "\(large) stays loaded for this chat. Another open chat uses \(medium).",
              "It asks first, naming what goes, what stays for the chat and what another chat uses")
        window.cancelUnloadOthers()
        await window.settled()
        check(window.unloadOthersRequest == nil && server.calls.withLock { $0 }.isEmpty, "Cancel unloads nothing")
        window.requestUnloadOthers(mine)
        window.confirmUnloadOthers(request)
        check(window.unloading(window.catalog.model(medium)!) && window.unloading(window.catalog.model("Qwen4-35B-A3B-Dflash2")!),
              "Both are taken at once, so that their buttons wait")
        await window.settled()
        check(server.calls.withLock { $0 } == ["unload \(medium)", "unload Qwen4-35B-A3B-Dflash2"] && window.unloadOthersRequest == nil
              && window.catalog.models.filter(\.loaded).map(\.id) == [large] && window.transitions.isEmpty,
              "Unload unloads each of them through oMLX, one after the other, and the chat's own model stays")
        window.requestUnloadOthers(mine)
        check(window.unloadOthersRequest == nil && window.others(of: mine).isEmpty, "With nothing else loaded there is nothing to ask")
        // Claude Code's tier models are its own as well: they answer its small requests.
        var tiers = LocalSettings()
        tiers.roles = [("Haiku", "Qwen4-35B-A3B-Dflash2")]
        var tiered = try Catalog.parse(list, tool: "claude", settings: tiers, defaultID: large)
        tiered.mark("Qwen4-35B-A3B-Dflash2", loaded: true)
        window.catalog = tiered
        check(window.own(mine) == [large, "Qwen4-35B-A3B-Dflash2"] && window.others(of: mine) == [medium] && window.own(theirs) == [medium],
              "A Claude Code chat's tier models stay with it. Another harness has none")
        for item in [mine, theirs, ended, updating] { window.terminals.close(item) }
        check(await until { !watch.running } && window.terminals.chats.isEmpty, "The checks leave no chat and no watch behind")
    }


    // MARK: - The sidebar

    /// A folder that git takes for a linked worktree of `origin` on `branch`: what `git worktree add` writes for it, without git.
    static func fakeWorktree(_ folder: URL, of origin: URL, branch: String) throws {
        let data = origin.appendingPathComponent(".git/worktrees/" + folder.lastPathComponent)
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: origin.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        try "../..\n".write(to: data.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        try "ref: refs/heads/\(branch)\n".write(to: data.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        try "gitdir: \(data.path)\n".write(to: folder.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
    }

    /// The chats of the sidebar's pictures, as the mocks have them: what each is called, its harness and how it is doing.
    enum Pretend { case run, work, done, wait(String), stopped }
    @MainActor static func pretend(_ folder: String, _ title: String, _ tool: String, _ kind: Pretend) -> OpenChat {
        let name = Harness.named(tool).name
        switch kind {
        case .run: return OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: title)
        case .work: return OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: "✳ " + title, activity: .working)
        case .done: return OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: title, attention: true,
                                          call: ChatCall.done.said(of: name))
        case .wait(let words): return OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: "· " + title, attention: true,
                                                      call: ChatCall(headline: name + " asks for permission", text: words))
        case .stopped: return OpenChat.still(folder: folder, model: large, tool: tool, phase: .ended(1), title: title, attention: true,
                                             call: ChatStop.call(code: 1, harness: name))
        }
    }

    /// Held by a picture's views alone, so that it is gone when they are.
    @MainActor final class PictureViews {
        struct Holder: ViewModifier {
            let views: PictureViews
            func body(content: Content) -> some View { content }
        }
        var holder: Holder { Holder(views: self) }
    }

    /// The sidebar as the owner chose it ("A, the tree put right", 22 December 2026), with the data of that picture: eight
    /// projects and nineteen chats, three at work, four that need the person. Open, folded with the pointer over a
    /// project, a project chosen, at its narrowest and widest with long names, before there is a project, and scrolled.
    static func renderSidebar(_ dir: URL, _ suffix: String, render: (AnyView, String, CGSize, () -> Bool) throws -> Void) throws {
        let sites = dir.appendingPathComponent("Sites")
        let names = ["shellstar", "coffee-store", "api-gateway", "docs-site", "mobile-app", "design-system", "studio-site", "brand-assets"]
        for name in names { try fm.createDirectory(at: sites.appendingPathComponent(name), withIntermediateDirectories: true) }
        let worktree = sites.appendingPathComponent("coffee-store-worktrees/cart-tests")
        try fakeWorktree(worktree, of: sites.appendingPathComponent("coffee-store"), branch: "cart-tests")
        func fresh(_ name: String, _ projects: [Project]) throws -> PickerState {
            let state = PickerState(store: Store(dir.appendingPathComponent(name)), handoff: { _ in fatalError("Unexpected launch during render") },
                                    chats: { _ in sample }, fetch: { _, _ in fatalError("Unexpected request during render") }, services: inert)
            state.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
            state.projects = projects
            state.arranged = true
            state.placed = projects.map(\.path)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            return state
        }
        /// A chat has waited for this many minutes, once the chats have been looked at.
        func waited(_ state: PickerState, _ minutes: [(OpenChat, Int)]) {
            let end = Date(timeIntervalSinceNow: 5)
            while state.terminals.waits.since.count < state.calling.count && Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
            for (chat, time) in minutes { state.terminals.waits.since[chat.id] = Date(timeIntervalSinceNow: -Double(time) * 60 - 20) }
        }
        // Two pinned, then by the last chat started; the worktree's own folder is remembered too, and not listed.
        let state = try fresh("settings", names.enumerated().map { Project(path: sites.appendingPathComponent($0.element).path, time: 1000 - $0.offset, pinned: $0.offset < 2) }
            + [Project(path: worktree.path, time: 10)])
        state.uses[sites.appendingPathComponent("mobile-app").path] = "codex"
        func at(_ name: String) -> String { sites.appendingPathComponent(name).path }
        let terminals = state.terminals
        let toolbar = pretend(at("shellstar"), "Fix the toolbar on resize", "claude", .work)
        toolbar.keepsAwake = true
        let folding = pretend(at("shellstar"), "Add sidebar folding", "claude", .wait("approve Bash: swift test --filter Sidebar"))
        let expired = pretend(at("coffee-store"), "An expired code still takes money off", "claude", .wait("approve Bash: npm install"))
        let cart = pretend(worktree.path, "Write tests for the cart", "pi", .work)
        let dark = pretend(at("coffee-store"), "Add dark mode to the settings page", "codex", .stopped)
        let contrast = pretend(at("design-system"), "Fix button contrast in dark mode", "claude", .wait("approve Bash: npm run test:contrast"))
        // Oldest first: the sidebar lists each project's newest chat on top.
        let chats = [
            pretend(at("shellstar"), "Write release notes", "claude", .run), pretend(at("shellstar"), "Explain the release script", "claude", .run),
            pretend(at("shellstar"), "Bump TerminalKit", "codex", .done), pretend(at("shellstar"), "Network tab tests", "opencode", .run), toolbar, folding,
            pretend(at("coffee-store"), "Move the prices to cents", "claude", .run), dark, cart, expired,
            pretend(at("api-gateway"), "Fix CORS headers", "claude", .run), pretend(at("api-gateway"), "Add OpenAPI docs", "codex", .run),
            pretend(at("api-gateway"), "Rate limit per key", "claude", .run),
            pretend(at("docs-site"), "Fix broken links", "opencode", .work), pretend(at("docs-site"), "Rebuild the search index", "claude", .done),
            pretend(at("mobile-app"), "Dark launch screen", "codex", .run), pretend(at("mobile-app"), "Push token refresh", "codex", .run),
            pretend(at("design-system"), "Update the button docs", "pi", .run), contrast,
        ]
        for chat in chats { terminals.add(chat) }
        state.show(cart)
        let groups = state.ownSidebar
        check(groups.map(\.project.name) == names && groups.map(\.chats.count) == [6, 4, 3, 2, 2, 2, 0, 0]
              && groups[1].chats.map(SidebarWords.title) == ["An expired code still takes money off", "Write tests for the cart", "Add dark mode to the settings page",
                                                             "Move the prices to cents"]
              && SidebarWords.ask(expired) == "Run npm install?" && SidebarWords.ask(dark) == "Stopped (exit code 1)" && state.calling.count == 4,
              "Many chats under their projects, the worktree's under its repository, newest first; four need the person · " + suffix)
        waited(state, [(folding, 4), (expired, 2), (dark, 9), (contrast, 21)])
        /// Draws the window once `ready` holds in it, and says whether it did. The app has one window, with one list that
        /// says which rows are in view. A closed picture's list is there a moment longer and said it too: the next one
        /// then took the row it had to scroll to for one in view, and stayed where it was. So each is gone before the next.
        func draw(_ state: PickerState, _ pointer: String?, _ name: String, _ size: CGSize, wide: CGFloat? = nil, ready: @escaping () -> Bool = { true }) throws -> Bool {
            weak var views: PictureViews?
            var held = false
            state.sidebarSpan = nil
            try autoreleasepool {
                let kept = PictureViews()
                views = kept
                let root = PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())).environment(\.sidebarWidth, wide)
                    .environment(\.sidebarPointer, pointer).environment(\.browserPaintsGlass, true).modifier(kept.holder)
                try render(AnyView(root), name + "-" + suffix, size) { held = held || ready(); return held }
            }
            let end = Date(timeIntervalSinceNow: 3)
            while views != nil && Date() < end { autoreleasepool { _ = RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) } }
            check(views == nil, "A picture's window is gone with its list before the next is drawn · " + name + "-" + suffix)
            return held
        }
        let size = CGSize(width: LauncherLayout.chat.width, height: 760)
        _ = try draw(state, nil, "Sidebar-Many", size)
        // The last chat shown: the list scrolls down to it.
        state.show(contrast)
        let row = state.sidebarRows.firstIndex { $0.id == SidebarRow.tag(contrast.id) } ?? 0
        check(try draw(state, nil, "Sidebar-Top", LauncherLayout.chat) { state.sidebarInView?.contains(row) == true && (state.sidebarInView?.lowerBound ?? 0) > 0 },
              "The list scrolls to a chat shown further down · " + suffix)
        state.show(cart)
        // Folded, each project keeps what needs the person and the chat shown, and says what goes on in the rest. The
        // pointer is over api-gateway.
        for name in names where name != "api-gateway" { state.fold(at(name), true) }
        let shut = state.ownSidebar
        check(shut[0].shown.map(\.id) == [folding.id] && shut[0].hidden == 5 && shut[0].hiddenMoods == [.working, .done] && shut[1].shown.count == 3
              && shut[1].hidden == 1 && shut[1].hiddenMoods.isEmpty && shut[2].hiddenMoods.isEmpty && shut[3].hiddenMoods == [.working, .done],
              "Folded projects keep what needs the person and the chat shown, and count and sign the rest · " + suffix)
        _ = try draw(state, at("api-gateway"), "Sidebar-Folded", size)
        state.fold("", false, every: true)
        state.select(state.projects.first { $0.path == at("coffee-store") }!)
        _ = try draw(state, nil, "Sidebar-Project", size)
        state.show(cart)
        state.columns = .detailOnly
        _ = try draw(state, nil, "Sidebar-Hidden", CGSize(width: size.width, height: 560))
        state.columns = .all
        // Long names, as narrow and as wide as the sidebar goes.
        let far = ["coffee-store-admin-dashboard-next", "Uporabniški priročnik 2026", "infra"]
        for name in far { try fm.createDirectory(at: sites.appendingPathComponent(name), withIntermediateDirectories: true) }
        let long = try fresh("long", far.enumerated().map { Project(path: at($0.element), time: 100 - $0.offset) })
        let why = pretend(at(far[0]), "Find out why an expired discount code still takes money off the total", "claude", .wait("approve Bash: pnpm turbo run test --filter=checkout"))
        let backup = pretend(at(far[2]), "Look into the nightly backup that fails", "hermes", .stopped)
        for chat in [pretend(at(far[0]), "Rename every OrderLineItemDiscountStrategy", "codex", .run), pretend(at(far[0]), "Migrate the whole order history to the new schema", "opencode", .work), why,
                     pretend(at(far[1]), "Preglej poglavje o vračilih", "claude", .done), backup] { long.terminals.add(chat) }
        long.show(long.terminals.chats[0])
        waited(long, [(why, 130), (backup, 185)])
        _ = try draw(long, nil, "Sidebar-Narrow", CGSize(width: 900, height: 560), wide: SidebarRoom.sidebar.least)
        _ = try draw(long, nil, "Sidebar-Wide", CGSize(width: 1000, height: 560), wide: SidebarRoom.sidebar.most)
        _ = try draw(try fresh("none", []), nil, "Sidebar-Start", CGSize(width: 900, height: 560))
        for state in [state, long] { for chat in state.terminals.chats { state.terminals.close(chat) } }
    }

    /// The window's sidebar: which projects it lists and in which order, the chats under them, folding, Close Finished
    /// Chats, the search, File › Open Recent, the keys, and which rows are in view for the capsule at the list's edge.
    static func sidebarList(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("sidebar"), sites = dir.appendingPathComponent("Sites")
        let store = Store(dir.appendingPathComponent("settings"))
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try store.setChatPlace(.terminal)
        let names = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india"]
        func at(_ name: String) -> String { sites.appendingPathComponent(name).path }
        for name in names { try fm.createDirectory(atPath: at(name), withIntermediateDirectories: true) }
        let worktree = sites.appendingPathComponent("alpha-worktrees/feature")
        try fakeWorktree(worktree, of: sites.appendingPathComponent("alpha"), branch: "feature")
        // The history: alpha the newest and india the oldest, and the worktree's folder after bravo. India is pinned.
        for (i, name) in names.enumerated() { try store.record(at(name), time: 1000 - 10 * i, limit: 50) }
        try store.record(worktree.path, time: 985, limit: 50)
        try store.edit(at("india"), operation: "toggle")
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var commands: [[String]] = []
        let state = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        state.catalog = result
        state.quit = {}
        state.reload()
        await state.settled()
        let terminals = state.terminals
        // Nobody looks: a chat that is shown keeps what it waits for.
        terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        func listed() -> [String] { state.ownSidebar.map(\.project.name) }
        func group(_ name: String) -> SidebarGroup? { state.sidebar.first { $0.project.name == name } }
        func project(_ name: String) -> Project { state.projects.first { $0.path == at(name) } ?? Project(path: at(name)) }

        check(listed() == ["india", "alpha", "bravo", "charlie", "delta", "echo"] && state.path == at("india"),
              "One list: pinned first, then the five newest projects, without the worktree's own folder; the first is selected")
        check(state.recentFolders.map(\.name) == ["alpha", "bravo", "feature", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india"],
              "Every remembered folder, newest first, is there for Open Recent")
        let recents = OpenRecentMenu.items(state)
        check(recents.map(\.title) == state.recentFolders.map(\.name) && recents.allSatisfy {
                  $0.action == #selector(AppDelegate.openRecent(_:)) && $0.isEnabled && $0.target == nil && $0.subtitle == nil
              } && recents.map { $0.representedObject as? String } == state.recentFolders.map(\.path)
              && recents.map(\.toolTip) == state.recentFolders.map { shortened($0.path) },
              "Open Recent has every folder by its name, with its path in the tooltip")
        let none = OpenRecentMenu.items(nil)
        check(none.count == 1 && none[0].title == "No Recent Folders" && !none[0].isEnabled, "Without a window, Open Recent says there is nothing")
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        // Open Recent asks the app for the window's state, which is there also while the window is closed.
        let file = MainMenu.make(target: target, action: #selector(Target.run(_:)), browser: { nil }, recent: { state })
            .bar.items.first { $0.title == "File" }?.submenu
        let titles = file?.items.map(\.title) ?? []
        let recent = file?.items.first { $0.title == "Open Recent" }?.submenu
        if let recent { recent.delegate?.menuNeedsUpdate?(recent) }
        check(titles.firstIndex(of: "Open Recent") == titles.firstIndex(of: "Open Folder…").map { $0 + 1 }
              && recent?.items.map(\.title) == state.recentFolders.map(\.name) && recent?.items.contains { $0.title == "Clear Menu" } == false,
              "File › Open Recent is under Open Folder…, and lists the folders when it opens")
        state.search = "zz"
        state.openRecent(at("hotel"))
        check(state.path == at("hotel") && state.search.isEmpty && listed() == ["india", "alpha", "bravo", "charlie", "delta", "echo", "hotel"],
              "Open Recent selects a project the list leaves out, and it is listed while it is selected")
        state.select(project("alpha"))
        check(listed() == ["india", "alpha", "bravo", "charlie", "delta", "echo"], "Selected elsewhere, it is left out again")
        state.openRecent(worktree.path)
        check(state.path == worktree.path && !listed().contains("feature") && state.sidebarSelection == at("alpha"),
              "A worktree's folder is not listed beside its repository while it is selected: the repository's row is selected")
        state.select(project("alpha"))

        // A chat started in a project brings it to the top of those that are not pinned.
        state.select(project("golf"))
        state.pickModel(large)
        await state.settled()
        state.launch("new")
        await state.settled()
        check(commands.last?.contains(at("golf")) == true && listed() == ["india", "golf", "alpha", "bravo", "charlie", "delta"],
              "Starting a chat moves its project to the top of the projects that are not pinned")
        // The history is written when a run ends. Read again, it moves nothing.
        try store.record(at("echo"), time: 5000, limit: 50)
        state.reload()
        await state.settled()
        check(listed() == ["india", "golf", "alpha", "bravo", "charlie", "delta"], "A run that ends moves no project")
        // A new folder goes to the top of the projects that are not pinned. One that is listed already stays where it is.
        let fresh = sites.appendingPathComponent("juliet")
        try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        state.choose(fresh.path)
        await state.settled()
        check(listed() == ["india", "juliet", "golf", "alpha", "bravo", "charlie"], "A new folder goes to the top of the projects that are not pinned")
        state.choose(at("charlie"))
        await state.settled()
        check(listed() == ["india", "juliet", "golf", "alpha", "bravo", "charlie"] && state.path == at("charlie"),
              "A folder that is listed already stays in its place, and one that was opened is still there without a chat")
        try store.edit(fresh.path, operation: "remove")
        state.reload()
        await state.settled()
        check(listed() == ["india", "golf", "alpha", "bravo", "charlie", "delta"], "until it is removed")

        // Open chats are listed under their projects, newest first. A chat in a worktree is under its repository.
        let first = OpenChat.still(folder: at("delta"), model: large, phase: .running, title: "✳ Tidy the parser")
        let second = OpenChat.still(folder: at("delta"), model: large, tool: "codex", phase: .running, title: "· Write the docs")
        let branch = OpenChat.still(folder: worktree.path, model: large, phase: .running, title: "Try the new layout")
        for chat in [first, second, branch] { terminals.add(chat) }
        check(listed() == ["india", "golf", "alpha", "bravo", "charlie", "delta", "echo", "foxtrot"]
              && group("delta")?.chats.map(\.id) == [second.id, first.id] && group("alpha")?.chats.map(\.id) == [branch.id]
              && !listed().contains("feature") && SidebarWords.title(first) == "Tidy the parser" && SidebarWords.title(second) == "Write the docs"
              && SidebarWorktree.of(worktree.path) == SidebarWorktree(origin: SidebarWorktree.realPath(at("alpha")), branch: "feature")
              && state.sidebarPlace(of: worktree.path) == at("alpha"),
              "Chats are under their project, newest first, without their harness's leading mark; a worktree's chats are under its repository")
        check(listed().filter { group($0)?.chats.isEmpty == true && $0 != "india" }.count == PickerState.idleProjects,
              "Projects with chats are listed besides the five newest without chats")
        // A chat that changes or closes moves nothing.
        let before = listed()
        first.attention = true
        first.call = ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm run test:contrast")
        check(listed() == before && SidebarWords.line(first) == "Approve Bash: npm run test:contrast" && SidebarMood.of(first) == .waiting,
              "A chat that waits moves nothing, and its second line says what for")
        second.attention = true
        second.call = ChatStop.call(code: 1, harness: second.harness.name)
        check(listed() == before && SidebarMood.of(second) == .stopped && SidebarWords.line(second) == "Stopped (exit code 1)",
              "A chat that stops moves nothing, and its second line says why, without the harness's name")
        for chat in [second, first] {
            state.requestClose(chat)
            state.confirmClose()
        }
        check(terminals.chats.map(\.id) == [branch.id] && listed() == before, "A project whose last chat closed keeps its place")
        // A chat that starts in the worktree brings its repository to the top.
        state.started(in: worktree.path)
        check(listed().prefix(3) == ["india", "alpha", "golf"], "A chat started in a worktree brings its repository to the top")

        // The search finds projects by their name or path and chats by their title or branch, under their project.
        state.search = "layout"
        check(listed() == ["alpha"] && group("alpha")?.shown.map(\.id) == [branch.id] && state.path == at("alpha"),
              "The search finds a chat by its title, under its project, which is selected")
        state.search = "feature"
        check(listed() == ["alpha", "feature"], "And a chat by its branch, and the worktree's folder by its name")
        state.search = "Claude"
        check(listed().isEmpty, "Not by its harness, which every chat of that harness has")
        state.search = ""
        // Typing a search letter by letter leaves the chat that is shown where it is while the search finds it.
        state.show(branch)
        for typed in ["l", "la", "lay", "layout", "layout "] {
            state.search = typed
            guard state.terminals.shownID == branch.id, state.sidebarSelection == SidebarRow.tag(branch.id) else { break }
        }
        check(state.terminals.shownID == branch.id && state.sidebarSelection == SidebarRow.tag(branch.id) && state.path == worktree.path,
              "The chat that is shown stays shown and selected while the search finds it")
        state.search = "bravo"
        check(state.terminals.shownID == nil && state.path == at("bravo") && state.sidebarSelection == at("bravo"),
              "A search that leaves it out shows the project it finds instead")
        state.search = ""

        // Folding. Only the person folds, and a folded project still shows what waits or stopped and the chat shown.
        let waiting = OpenChat.still(folder: at("alpha"), model: large, phase: .running, title: "Waits", attention: true,
                                     call: ChatCall(headline: "Claude Code asks for permission", text: "approve Edit"))
        let stopped = OpenChat.still(folder: at("alpha"), model: large, phase: .ended(2), title: "Stopped")
        let done = OpenChat.still(folder: at("alpha"), model: large, phase: .ended(0), title: "Finished")
        let kept = OpenChat.kept(KeptChat(folder: at("alpha"), harness: "claude", model: large, session: nil),
                                 font: TerminalFont.font(TerminalFont.standard), theme: .light)
        let quiet = OpenChat.still(folder: at("alpha"), model: large, phase: .running, title: "Quiet")
        for chat in [waiting, stopped, done, kept, quiet] { terminals.add(chat) }
        check(group("alpha")?.folded == false && group("alpha")?.shown.count == 6, "Projects are open until the person folds them")
        // Window › Next Chat Needing You (⌥⌘A): from the chat shown to each chat whose mark asks for the person, in the order
        // of Show Next Chat and round again, past one that runs quietly, one that ended well and one kept from the last run.
        state.show(quiet)
        let open = state.chatsInOrder, from = open.firstIndex { $0 === quiet } ?? 0
        let needing = (1 ... open.count).map { open[(from + $0) % open.count] }.filter { SidebarMood.needsYou($0) }.map(\.id)
        var visited: [OpenChat.ID?] = []
        for _ in needing.indices {
            state.perform(.nextNeeding)
            visited.append(terminals.shownID)
        }
        check(needing.contains(waiting.id) && needing.contains(stopped.id) && !needing.contains(quiet.id) && !needing.contains(done.id)
              && !needing.contains(kept.id) && visited == needing.map(Optional.some) && terminals.takeFocusRequest() && state.title(.nextNeeding) == "Next Chat Needing You",
              "Next Chat Needing You shows each chat that waits or stopped in turn, gives it the keyboard, and passes over the others")
        state.show(quiet)
        state.fold(at("alpha"), true)
        check(group("alpha")?.shown.map(\.id) == [quiet.id, stopped.id, waiting.id] && group("alpha")?.hidden == 3,
              "Folded, a project shows what waits or stopped and the chat shown, and counts the rest")
        state.search = "Finished"
        check(group("alpha")?.folded == false && group("alpha")?.shown.map(\.id) == [done.id], "While searching, matches in a folded project show")
        state.search = ""
        check(group("alpha")?.folded == true, "Cleared, the folding is back")
        await state.settled()
        check(store.folded() == [at("alpha")], "Which projects are folded is kept")
        let again = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        again.reload()
        check(again.folded == [at("alpha")], "And read when the window opens again")
        let other = OpenChat.still(folder: at("charlie"), model: large, phase: .running, title: "Elsewhere")
        terminals.add(other)
        state.fold("", true, every: true)
        check(state.folded == [at("alpha"), at("charlie")] && state.sidebar.filter { !$0.chats.isEmpty }.allSatisfy(\.folded),
              "Option-click folds every project with chats")
        state.fold("", false, every: true)
        check(state.folded.isEmpty, "And opens every one")
        state.requestClose(other)
        state.confirmClose()
        await state.settled()
        check(store.folded().isEmpty, "Nothing folded leaves nothing kept")

        // Close Finished Chats: those that ended and those from the last run, never one that runs.
        check(Set(state.finishedChats(in: at("alpha")).map(\.id)) == [stopped.id, done.id, kept.id], "Finished chats are those that ended, and the kept ones")
        state.closeFinished(in: at("alpha"))
        check(Set(terminals.chats.map(\.id)) == [branch.id, waiting.id, quiet.id] && state.closeRequest == nil && state.finishedChats(in: at("alpha")).isEmpty,
              "Close Finished Chats closes them and asks about nothing")

        // The keys. Left on a chat selects its project; left folds it, right opens it; with Option, every project.
        @discardableResult
        func send(_ code: UInt16, option: Bool = false, _ letter: String = "") async -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: option ? [.option] : [], timestamp: 0, windowNumber: 0,
                                         context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
            let handled = state.key(event)
            await state.settled()
            return handled
        }
        state.show(waiting)
        check(await send(123) && state.terminals.shownID == nil && state.path == at("alpha"), "Left on a chat selects its project")
        check(await send(123) && state.folded == [at("alpha")], "Left on a project folds it")
        check(await !send(123) && state.folded == [at("alpha")], "Left on a folded project goes on to the list")
        check(await send(124) && state.folded.isEmpty, "Right opens it")
        check(await send(123, option: true) && state.folded == [at("alpha")], "Option-Left folds every project with chats")
        check(await send(124, option: true) && state.folded.isEmpty, "Option-Right opens them")
        let rows = state.sidebarRows.filter(\.selectable).map(\.id)
        let alphaRow = rows.firstIndex(of: at("alpha"))!
        await send(125)
        check(state.sidebarSelection == rows[alphaRow + 1] && state.terminals.shownID == quiet.id, "Down from a project goes to its first chat")
        await send(126)
        await send(126)
        check(state.sidebarSelection == rows[alphaRow - 1], "Up goes over the rows as the list has them")
        state.select(project("india"))
        await send(126)
        await send(126)
        check(state.path == LooseChats.folder && rows.prefix(2) == [LooseChats.folder, at("india")] && !fm.fileExists(atPath: LooseChats.folder),
              "The arrows stop at the ends of the list, whose first row is Chats, also before there are any")
        await send(19, "2")
        check(state.path == state.ownSidebar[1].project.path, "A digit selects that project of the list, without the Chats that nobody has used")
        state.select(project("india"))
        let right = await send(124), left = await send(123)
        check(!right && !left, "Left and Right on a project without chats go on to the list")

        // Which rows are in view, so that a chat that is shown is scrolled to only when it is out of view.
        let many = (0 ..< 30).map { OpenChat.still(folder: at("india"), model: large, phase: .running, title: "Chat \($0)") }
        for chat in many { terminals.add(chat) }
        state.select(project("india"))
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray)),
                                         size: LauncherLayout.chat, appearance: nil)
        defer { window.contentViewController = nil; window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        check(await until(.seconds(5)) { state.sidebarInView != nil }, "The list says which of its rows are in view")
        check(state.sidebarInView?.lowerBound == 0 && (state.sidebarInView?.count ?? 0) < state.sidebarRows.count, "The first ones, and not all of them")
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        guard let table = views(window.contentView!.superview ?? window.contentView!).compactMap({ $0 as? NSOutlineView }).first,
              let scroll = table.enclosingScrollView else { fatalError("FAILED: no sidebar list") }
        state.show(waiting)
        let index = state.sidebarRows.firstIndex { $0.id == SidebarRow.tag(waiting.id) }!
        check(await until(.seconds(5)) { state.sidebarInView?.contains(index) == true }, "Shown, the chat is scrolled into view")
        func place(_ row: Int) -> CGFloat { table.convert(table.rect(ofRow: row), to: nil).minY }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        check(await until(.seconds(5)) { state.sidebarInView?.lowerBound == 0 }, "Scrolled by hand, the list says so")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: 12).minY - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        check(await until(.seconds(5)) { state.sidebarInView?.lowerBound == 12 }, "Scrolled down by hand as well")
        // A chat above that comes to need the person moves no row in view: the bell counts it, and nothing comes in the list.
        window.contentView?.layoutSubtreeIfNeeded()
        let atFirst = place(16), above = many[29 - 2], called = state.calling.count
        above.attention = true
        above.call = ChatCall(headline: "Claude Code is waiting for you")
        check(state.calling.count == called + 1, "A chat out of view that comes to wait is counted by the bell")
        above.attention = false
        above.call = nil
        try? await Task.sleep(for: .milliseconds(300))
        window.contentView?.layoutSubtreeIfNeeded()
        check(place(16) == atFirst, "And seen again, the rows stand where they stood")

        // The row that is chosen is grey, and in the accent colour only while keys move the selection. The list draws none itself.
        check(table.selectionHighlightStyle == .none, "The list leaves the row that is chosen to the app")
        let keys = SidebarKeys()
        keys.attach(table)
        window.makeFirstResponder(table)
        check(!keys.lead, "A click gives the list the keyboard, and the row stays grey")
        keys.moved()
        check(keys.lead && window.firstResponder === table, "A key moves the selection: the row has the accent colour")
        keys.pressed(window)
        check(!keys.lead && window.firstResponder === table, "The next click makes it grey, and the list keeps the keyboard")
        keys.moved()
        window.makeFirstResponder(nil)
        check(!keys.lead, "It is grey as well once the keyboard is elsewhere")
        keys.moved()
        check(keys.lead && window.firstResponder === table, "With the keyboard nowhere, a key brings it to the list")
        window.makeFirstResponder(nil)
        await send(125)
        check(window.firstResponder === table, "An arrow in the window does the same")
        table.selectionHighlightStyle = .regular
        state.show(many[3])
        check(await until(.seconds(5)) { table.selectionHighlightStyle == .none },
              "Should SwiftUI give the list its own selection back, the next update takes it away again")

        // Rows that come, go or fold while every row is in view change no frame and scroll nothing: the list counts its
        // rows in view again.
        func whole() -> Bool { state.sidebarInView == 0 ..< state.sidebarRows.count }
        for chat in many { terminals.close(chat) }
        check(await until(.seconds(5)) { whole() }, "With few rows every one is in view")
        let newer = (0 ..< 3).map { OpenChat.still(folder: at("india"), model: large, phase: .starting, title: "New \($0)") }
        for chat in newer { terminals.add(chat) }
        check(await until(.seconds(5)) { whole() }, "New chats on top move the others down, still in view")
        state.fold(at("india"), true)
        check(await until(.seconds(5)) { whole() }, "Folding above them moves them up, and they are still in view")
        state.fold(at("india"), false)
        for chat in terminals.chats { terminals.close(chat) }

        // A row partly under the search field or the bar at the bottom is in view while a line of it shows: the second line
        // of a chat that waits is enough, and a sliver is not. A new window lays out its rows of two lines from the start.
        window.contentViewController = nil
        window.close()
        func waiter(_ title: String) -> OpenChat {
            OpenChat.still(folder: at("india"), model: large, phase: .running, title: title, attention: true,
                           call: ChatCall(headline: "Claude Code asks for permission", text: "approve Edit"))
        }
        let top = waiter("Waits on top"), lower = waiter("Waits lower")
        let filler = (0 ..< 30).map { OpenChat.still(folder: at("india"), model: large, phase: .running, title: "Filler \($0)") }
        // Newest first: the one on top is india's first chat, and the lower one has 22 chats above it.
        for chat in filler.prefix(8) + [lower] + filler.dropFirst(8) + [top] { terminals.add(chat) }
        state.select(project("india"))
        state.sidebarSpan = nil
        let framed = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray)),
                                         size: LauncherLayout.chat, appearance: nil)
        defer { framed.contentViewController = nil; framed.close() }
        framed.contentView?.layoutSubtreeIfNeeded()
        guard await until(.seconds(5), { state.sidebarInView != nil }),
              let list = views(framed.contentView!.superview ?? framed.contentView!).compactMap({ $0 as? NSOutlineView }).first,
              let clip = list.enclosingScrollView else { fatalError("FAILED: no sidebar list in the second window") }
        func row(_ id: UUID) -> (index: Int, rect: NSRect) {
            let index = state.sidebarRows.firstIndex { $0.id == SidebarRow.tag(id) } ?? 0
            return (index, list.convert(list.rect(ofRow: index), to: clip.contentView))
        }
        func scrolled(to y: CGFloat) {
            clip.contentView.scroll(to: NSPoint(x: 0, y: y))
            clip.reflectScrolledClipView(clip.contentView)
        }
        let (topRow, high) = row(top.id)
        scrolled(to: high.maxY - 14 - clip.contentInsets.top)
        let secondLine = await until(.seconds(5)) { state.sidebarInView?.lowerBound == topRow }
        check(high.height > 30 && secondLine, "With only its second line under the search field, a chat that waits is in view")
        scrolled(to: high.maxY - 5 - clip.contentInsets.top)
        check(await until(.seconds(5)) { state.sidebarInView?.lowerBound == topRow + 1 }, "With less than a line of it there, it is out of view above")
        func bottom() -> CGFloat { clip.contentView.bounds.height - clip.contentInsets.bottom }
        let (lowRow, low) = row(lower.id)
        scrolled(to: low.minY + 14 - bottom())
        check(await until(.seconds(5)) { state.sidebarInView?.contains(lowRow) == true },
              "With only its first line over the bar at the bottom, a chat that waits is in view too")
        try? await Task.sleep(for: .milliseconds(300))
        scrolled(to: low.minY + 5 - bottom())
        check(await until(.seconds(5)) { state.sidebarInView.map { $0.upperBound - 1 } == lowRow - 1 },
              "And with less than a line of it there, it is out of view below")

        // A worktree on show has no row: its project's stands chosen for it, and a click there brings the project's page.
        state.openRecent(worktree.path)
        try? await Task.sleep(for: .milliseconds(300))
        framed.contentView?.layoutSubtreeIfNeeded()
        let its = state.sidebarRows.firstIndex { $0.id == at("alpha") } ?? 0, stood = state.path == worktree.path && state.sidebarSelection == at("alpha")
        list.selectRowIndexes([its], byExtendingSelection: false)
        check(await until(.seconds(5)) { state.path == at("alpha") } && stood && state.terminals.shownID == nil && list.selectedRow == its,
              "A click on a project's row brings its page while a worktree without a row is on show: \(state.path)")

        // The row is chosen now, so that the list has nothing new to say of a click on it: the click itself brings the keyboard.
        let clicks = SidebarKeys()
        clicks.attach(list)
        func press(_ row: Int, x: CGFloat, y: CGFloat) async {
            let place = list.rect(ofRow: row), spot = list.convert(NSPoint(x: place.minX + x, y: place.minY + y), to: nil)
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: framed.windowNumber,
                                   context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            // The list follows the mouse in a loop of its own: the button's release waits for it.
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            let down = event(.leftMouseDown)
            clicks.clicked(down)
            framed.sendEvent(down)
            while let next = NSApp.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true) { framed.sendEvent(next) }
            try? await Task.sleep(for: .milliseconds(200))
        }
        let asked = Shared(0), listening = NotificationCenter.default.addObserver(forName: ChatAttachments.focusing, object: nil, queue: nil) { _ in asked.update { $0 += 1 } }
        defer { NotificationCenter.default.removeObserver(listening) }
        state.settleDraft()
        try? await Task.sleep(for: .milliseconds(300))
        var taken: [Bool] = []
        for (x, y) in [(CGFloat(70), CGFloat(12)), (70, 2), (150, 12), (14, 12)] {
            framed.makeFirstResponder(list)
            await press(its, x: x, y: y)
            taken.append(await until(.seconds(5)) { WritingField.holds(framed) })
        }
        check(taken.allSatisfy { $0 } && state.path == at("alpha") && state.terminals.shownID == nil,
              "A click anywhere on the row of the project on show puts the cursor into its field: \(taken)")
        func place(_ chat: OpenChat) -> Int { state.sidebarRows.firstIndex { $0.id == SidebarRow.tag(chat.id) } ?? 0 }
        // The list's own click leads to what the chosen chat asks, and only then.
        clicks.again = { state.clickedAgain() }
        let asks = FakeChatEngine(), asker = ChatSessionController(harness: "claude", folder: at("india"), model: large, session: nil) { _ in asks }
        let inquirer = OpenChat.still(folder: at("india"), model: large, phase: .running, title: "Asks")
        inquirer.enterChat(asker, resting: true)
        terminals.add(inquirer)
        try await asker.send("Go")
        state.show(inquirer)
        _ = await until(.seconds(5)) { list.selectedRow == place(inquirer) }
        func click(_ row: Int) {
            let area = list.rect(ofRow: row), spot = list.convert(NSPoint(x: area.midX, y: area.midY), to: nil)
            clicks.clicked(NSEvent.mouseEvent(with: .leftMouseDown, location: spot, modifierFlags: [], timestamp: 0, windowNumber: framed.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        scrolled(to: row(inquirer.id).rect.midY - clip.contentView.bounds.height / 2)
        try? await Task.sleep(for: .milliseconds(200))
        click(place(inquirer))
        let calm = asker.leads
        await asks.say(.question(id: "q", ChatQuestion(parts: [.init(text: "Which?", choices: [.init(label: "This")])])))
        _ = await until(.seconds(5)) { asker.question == "q" }
        click(place(inquirer) + 1)
        let beside = asker.leads
        click(place(inquirer))
        check(calm == 0 && beside == 0 && asker.leads == 1 && state.terminals.shownID == inquirer.id, "A click on the chosen chat's row leads to its question, once it has one: \(calm), \(beside), \(asker.leads)")
        terminals.close(inquirer)
        state.visit(Project(path: at("alpha")), click: false)
        _ = await until(.seconds(5)) { state.terminals.shownID == nil }

        // Typing in the search may choose another project, or bring a project's page in a chat's place: neither takes the cursor.
        asked.set(0)
        state.search = "bravo"
        let went = await until(.seconds(5)) { state.path == at("bravo") }
        state.settleDraft()
        try? await Task.sleep(for: .milliseconds(400))
        let passed = state.drafts.passing == at("bravo") && state.drafts.focus == nil && asked.get() == 0
        state.search = ""
        state.show(lower)
        state.search = "charlie"
        try? await Task.sleep(for: .milliseconds(400))
        check(went && passed && state.terminals.shownID == nil && state.drafts.passing == at("charlie") && asked.get() == 0,
              "A page that comes while one types in the search leaves the cursor there: \(asked.get())")
        state.search = ""
        state.visit(Project(path: at("alpha")), click: false)

        // The bell and New Chat stand over the sidebar, and while it is hidden at the start of the window's bar: one item, in view.
        func tops() -> [NSToolbarItem] { framed.toolbar?.items.filter { $0.view.map { ToolbarMarker.marks($0, .sidebar) } ?? false } ?? [] }
        func inBar() -> Bool {
            framed.contentView?.superview?.layoutSubtreeIfNeeded()
            let found = tops()
            return found.count == 1 && found.allSatisfy { framed.toolbar?.visibleItems?.contains($0) == true && $0.view?.window === framed }
        }
        func edge() -> CGFloat { tops().first?.view.map { $0.convert($0.bounds, to: nil).maxX } ?? 0 }
        check(await until(.seconds(5)) { inBar() } && edge() < SidebarRoom.sidebar.ideal && state.callers == 2, "The bell and New Chat are over the sidebar, in one item")
        // What VoiceOver hears of them: SwiftUI gives the toolbar's item one name, and each button in it must have its own.
        enhancedAccessibility(true)
        func heard(_ role: String, _ name: String) -> Bool { elements(framed).contains { $0.role == role && $0.text == name } }
        check(await until(.seconds(5)) { heard("AXButton", "2 chats need you") && heard("AXPopUpButton", "New Chat") }, "VoiceOver hears how many chats need the person, and New Chat")
        let asking = list.view(atColumn: 0, row: topRow, makeIfNecessary: true).flatMap { cell in elements(framed, from: cell).first { !$0.text.isEmpty } }
        check(asking?.role == "AXStaticText" && asking?.text == "Waits on top, Claude Code, Approve Edit" && asking?.value == "Needs attention",
              "A chat's row says its title, its harness, what it asks and how it is: \(asking?.role ?? "-"), \(asking?.text ?? "-"), \(asking?.value ?? "-")")
        enhancedAccessibility(false)
        state.columns = .detailOnly
        check(await until(.seconds(5)) { inBar() && edge() > 100 }, "With the sidebar hidden they are in the window's bar, and not in its menu: \(tops().count), \(edge())")
        state.columns = .all
        check(await until(.seconds(5)) { inBar() && edge() < SidebarRoom.sidebar.ideal }, "Shown again, they are back over it")
        for chat in terminals.chats { terminals.close(chat) }

        // Until the conversation has a title, a new chat's row says so, not the name its program gives its terminal.
        let named = [("✳ Claude Code", "claude"), ("Claude Code", "claude"), ("codex", "codex"), ("OpenCode", "opencode"),
                     ("Hermes Agent", "hermes"), ("π - alpha", "pi"), ("Codex · alpha", "codex")].map { title, tool in
            OpenChat.still(folder: at("alpha"), model: large, tool: tool, phase: .running, title: title)
        }
        let starting = OpenChat.still(folder: at("alpha"), model: large, phase: .starting, title: "✳ Claude Code")
        let titled = OpenChat.still(folder: at("alpha"), model: large, phase: .running, title: "✳ Fix the Claude Code hook")
        check(named.allSatisfy { SidebarWords.title($0) == "New chat" } && SidebarWords.title(starting) == "New chat"
              && SidebarMood.of(starting) == .starting && SidebarWords.title(titled) == "Fix the Claude Code hook",
              "A new chat is a New chat while its terminal's title is only its program's name, and starts with the dotted mark")
        let marked = [("✳ [think] Say hi", "[think] Say hi"), ("\u{2810} (draft) notes", "(draft) notes"), ("· \"Quoted\" words", "\"Quoted\" words"),
                      ("✳ /init the project", "/init the project"), ("• $5 budget", "$5 budget")]
        check(marked.allSatisfy { title, shown in
            SidebarWords.title(OpenChat.still(folder: at("alpha"), model: large, phase: .running, title: title)) == shown
        }, "The program's mark goes from a title, and the conversation's own first bracket, quote or slash stays")

        try await sidebarWorktree(dir, result)
        try await sidebarCalls(temp)
    }

    /// A worktree made with the app's own Worktree… sheet, by git, from a pinned repository with one commit whose folder
    /// is listed by its real path, as Finder hands it over. git writes real paths, /private/var for /var, and Foundation's
    /// standard form of a path takes /private off again: the chat in the worktree is still listed under the repository.
    static func sidebarWorktree(_ dir: URL, _ result: Catalog) async throws {
        guard let real = Git.tool() else { return }
        guard let pointer = realpath(dir.path, nil) else { fatalError("FAILED: The checks' folder has a real path") }
        let home = URL(fileURLWithPath: String(cString: pointer)).appendingPathComponent("made")
        free(pointer)
        let coffee = home.appendingPathComponent("Sites/coffee-store"), throwaway = home.appendingPathComponent("home")
        for folder in [coffee, throwaway] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let quiet = ["HOME": throwaway.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                     "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid", "GIT_COMMITTER_NAME": "Test",
                     "GIT_COMMITTER_EMAIL": "test@example.invalid"]
        func git(_ arguments: String...) -> Bool {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: real)
            task.arguments = ["-C", coffee.path, "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main"] + arguments
            task.environment = quiet
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { return false }
            task.waitUntilExit()
            return task.terminationStatus == 0
        }
        try "x".write(to: coffee.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        guard git("init", "-q"), git("add", "."), git("commit", "-q", "-m", "one") else { fatalError("FAILED: git coffee-store") }
        let store = Store(home.appendingPathComponent("settings"))
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try store.setChatPlace(.terminal)
        try store.record(coffee.path, time: 1000, limit: 50)
        try store.edit(coffee.path, operation: "toggle")
        var services = inert
        services.worktree = { await Git.addWorktree($0, tool: real, shell: ChatShell(path: "/bin/sh", flags: []), environment: quiet) }
        services.repository = { Git.repository($0) }
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: services)
        state.catalog = result
        state.quit = {}
        state.reload()
        await state.settled()
        state.select(Project(path: coffee.path))
        await state.settled()
        state.perform(.worktreeChat)
        state.show(.worktree)
        state.worktreeDraft = "checkout-flow"
        state.nameWorktree()
        state.makeWorktree(try! state.plannedWorktree().get())
        check(await until { !state.worktreeBusy && state.projects.contains { $0.path.hasSuffix("/coffee-store-checkout-flow") } } && state.worktreeFault.isEmpty,
              "git makes the worktree, and its folder joins the projects")
        await state.settled()
        guard let tree = state.projects.first(where: { $0.path.hasSuffix("/coffee-store-checkout-flow") })?.path else { return }
        if coffee.path.hasPrefix("/private/") {
            check(!tree.hasPrefix("/private/") && SidebarWorktree.realPath(tree) == "/private" + tree,
                  "The worktree's folder is spelled without /private, as Foundation has it, and the repository with it")
        }
        // The worktree is selected while its model is still to choose, before a chat runs in it. Its folder has no row
        // beside its repository then either: the repository's row is selected for it.
        check(state.path == tree && state.screen == .models && state.terminals.shownID == nil
              && state.ownSidebar.map(\.project.path) == [coffee.path] && state.sidebarSelection == coffee.path,
              "While Choose Model is open for the new worktree, its folder has no row of its own, and its repository's is selected")
        state.show(.projects)
        let chat = OpenChat.still(folder: tree, model: large, phase: .running, title: "Add input validation")
        state.terminals.add(chat)
        state.show(chat)
        let groups = state.ownSidebar
        check(state.sidebarPlace(of: tree) == coffee.path && groups.map(\.project.path) == [coffee.path] && groups[0].chats.map(\.id) == [chat.id]
              && SidebarWorktree.of(tree)?.branch == "checkout-flow",
              "The chat in the new worktree is listed under its pinned repository, and the worktree's folder is not a project row")
        state.search = "checkout"
        check(state.sidebar.map(\.project.path) == [coffee.path, tree], "A search still finds the worktree's folder")
        state.search = ""
        check(state.recentFolders.map(\.path).contains(tree), "Open Recent lists it, as every folder a chat has started in")
        state.terminals.close(chat)
    }
}
