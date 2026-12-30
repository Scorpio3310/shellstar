import Foundation

// Splash has one model for as long as its server runs, so the app sees to it that it is the one that a chat needs: as the person chooses it,
// and before a message of a chat goes to it. Which chat's turn it is the engine's line says (`ChatTurns`), as for every engine; where two
// chats run on two models it holds whatever is set, since the second one's would end the first one's reply.

extension PickerState {
    /// Whether Splash is on this Mac.
    var splashThere: Bool { present(engine(.splash)) }
    /// Under Settings › Engine › Default Engine while Splash is that: how it is, as it has no server until a model is chosen.
    var splashFinding: String {
        guard defaultEngine == .splash else { return "" }
        guard splashThere else { return "Splash is not on this Mac" }
        let models = catalog(of: engine(.splash), for: tool).models
        if let coming = models.first(where: { loading($0, on: engine(.splash)) }) { return "Splash is loading \(coming.id)" }
        return models.first(where: \.loaded).map { "Splash runs \($0.id)" } ?? "Splash starts with the model you choose, and has one at a time"
    }

    /// The models that open chats have on Splash.
    var splashModels: Set<String> { Set(terminals.chats.filter { !$0.over && $0.mode != .update && runs($0).kind == .splash }.map(Self.model(of:))) }
    private static func model(of chat: OpenChat) -> String { chat.conversation?.model ?? chat.model }
    /// The chats at work on Splash with another model than this one, which would go with it.
    private func others(than id: String, but chat: OpenChat?) -> [OpenChat] {
        let working = terminals.turns.atWork(EngineKind.splash.rawValue, but: chat?.id)
        return terminals.chats.filter { working.contains($0.id) && Self.model(of: $0) != id }
    }

    /// What has Splash take up a chat's model before a message or a program of it goes, and says why it could not. Nil for a chat on another
    /// engine, which loads what it is asked for.
    func splash(_ chat: OpenChat) -> (@MainActor () async -> String?)? {
        let runs = chat.madeOn ?? runs(chat)
        // One that the person starts themselves, as a custom endpoint: only its window is looked at.
        if let endpoint = runs as? EndpointEngine, endpoint.settings.preset == .splash {
            return { [weak self, weak chat] in if let self, let chat { await follow(chat, to: endpoint) }; return nil }
        }
        guard let target = runs as? SplashEngine else { return nil }
        return { [weak self, weak chat] in
            guard let self, let chat else { return nil }
            return await take(up: Self.model(of: chat), for: chat, on: target)
        }
    }
    /// Splash may have started again since the chat's program did: with another context window, or at another port, where another program took its own.
    /// The program goes by what it was told as it started. With a window that is shorter than the real one it compacts again and again, and with a
    /// longer one its prompts don't fit. So it starts again, on the same conversation, before the message goes.
    private func follow(_ chat: OpenChat, to target: any Engine) async {
        guard chat.conversation?.running == true else { return }
        var behind = chat.splashPort.map { $0 != target.port() } ?? false
        // A server that had to start its engine again may have a little less: a harness keeps more than that free.
        if !behind, let told = chat.told, let now = await SplashSaid.window(target), abs(now - told) > told / 20 { behind = true }
        guard behind else { return }
        // What it runs in the background goes with it, and it was no switch of the person's that said so before.
        let servers = EndedServers.ports(of: chat)
        if !servers.isEmpty {
            chat.conversation?.note("Splash started again, so \(chat.harness.name) did too. \(EndedServers.ended(servers))Ask \(chat.harness.name) to start \(servers.count == 1 ? "it" : "them") again if you need \(servers.count == 1 ? "it" : "them").")
        }
        (chat.splashPort, chat.told) = (nil, nil)
        await chat.restartChat(keepsQueue: true)
    }
    /// Why Splash can't take up a model now: another chat is at work on another. Nil where it can, and on any other engine.
    func splashHolds(_ id: String, on target: any Engine, but chat: OpenChat? = nil) -> String? {
        guard target.kind == .splash, let other = others(than: id, but: chat).first else { return nil }
        return "Splash has one model at a time, and \(other.name) is at work on \(Self.model(of: other)). Wait for it, or stop it there."
    }
    private func take(up id: String, for chat: OpenChat, on target: SplashEngine) async -> String? {
        // Nobody is there to answer a question about a task of Run Later, or a chat on its own.
        let who = chat.unattended || chat.away != nil ? nil : asker
        for _ in 0 ..< 3 {
            let stands = await target.stands(id)
            var ready = target
            if stands {
                let (again, why) = await woken(id, target, but: chat, asker: who)
                if let why { return why }
                guard let again else { await follow(chat, to: target); return nil }
                ready = again
            } else {
                // The person had it go before its turn, or its program starts beside another chat's reply.
                if let why = splashHolds(id, on: target, but: chat) { return why }
                if let (model, active) = await answering(target, than: id) {
                    if let who { Asker.$now.withValue(who) { askSwitch(from: model, to: id, on: target, for: chat.tool, chats: [], active: active) } }
                    return "Splash has one model at a time, and it \(active == nil ? "doesn’t say whether it is answering a request" : "is answering a request of another program") with \(model). Switch, or send the message again once that is done."
                }
            }
            chat.loads = true
            if !stands {
                let (settled, why) = await settle(id, target, asker: who)
                if let why { chat.loads = false; return why }
                ready = settled
            }
            let outcome = await bring(id, on: ready, for: chat.tool, again: stands)
            terminals.turns.keep(chat.id)
            chat.loads = false
            switch outcome {
            case .done: await follow(chat, to: target); return nil
            case .failed(let words): return words + freeing(id, target)
            // Another model was chosen meanwhile. This chat's message is newer.
            case .pending: continue
            }
        }
        return "Splash was given another model meanwhile. Send the message again."
    }

    /// A model that was chosen starts at once, in the background, as its start takes a while. On every other engine the first message loads it.
    /// `asks`: where another chat's reply would end for it, the person is asked first. `wakes`: Load was pressed, for a model that may only rest.
    func start(_ id: String, on target: any Engine, for tool: String, asks: Bool = false, wakes: Bool = false) {
        guard let splash = target as? SplashEngine else { return }
        let asker = Asker.now
        Task {
            let stands = await splash.stands(id)
            guard wakes || !stands else { return }
            let others = stands ? [] : others(than: id, but: nil)
            if asks, !others.isEmpty {
                // Its own reply had been stopped, or it waits for the chat's: then the next message brings the model.
                return askSwitch(from: Self.model(of: others[0]), to: id, on: target, for: tool, chats: others.map(\.name))
            }
            if asks, !stands, let (model, active) = await answering(splash, than: id) { return askSwitch(from: model, to: id, on: target, for: tool, chats: [], active: active) }
            let rest: (again: SplashEngine?, why: String?) = stands ? await woken(id, splash, but: nil, asker: heardAsker(asker)) : (again: nil, why: nil)
            let (ready, why) = stands ? (rest.again ?? splash, rest.why) : await settle(id, splash, asker: heardAsker(asker))
            // The question says it.
            if why != nil { return }
            if case .failed(let words) = await bring(id, on: ready, for: tool, wakes: wakes, again: rest.again != nil) { say(words + freeing(id, splash), to: asker) }
        }
    }

    /// A chat that starts in a terminal: its harness waits there for its model, and the app starts it once no other chat's reply would end.
    func bringForTerminal(_ chat: OpenChat) {
        guard let target = runs(chat) as? SplashEngine else { return }
        let id = Self.model(of: chat)
        SplashRefusal.clear(target.folder)
        Task { [weak self, weak chat] in
            while let self, let chat, !chat.over {
                guard await !target.stands(id) else { chat.told = await SplashSaid.window(target); return }
                if others(than: id, but: chat).isEmpty {
                    guard let words = await take(up: id, for: chat, on: target) else { chat.told = await SplashSaid.window(target); return }
                    notice = words
                    return await refused(id, words, chat, target)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The start of a model for a chat in a terminal was refused, and the harness waits there. A question may have come with that: it goes on waiting
    /// while that stands, and while what the person said to it has the model come. Then it is told why it won't.
    private func refused(_ id: String, _ words: String, _ chat: OpenChat, _ target: SplashEngine) async {
        var quiet = ContinuousClock.now
        while quiet.duration(to: .now) < splashDesk.grace {
            try? await Task.sleep(for: .milliseconds(250))
            if chat.over { return }
            if await target.stands(id) { chat.told = await SplashSaid.window(target); return }
            let asked = splashDesk.lacking?.model == id || splashDesk.wanting?.model == id || splashDesk.narrow?.model == id || unloadRequest?.next == id
            if asked || splashDesk.clearing == id || change(of: id, on: target) != nil || splashDesk.loads.values.contains(where: { $0.draftFor == id && $0.runs }) { quiet = .now }
        }
        SplashRefusal(model: id, words: words, at: Date()).write(target.folder)
    }

    /// What Splash answers now with another model than this one, or with this one where that is to start again, for somebody whom the window doesn't
    /// know: a chat in the Terminal app, or any other program. A reply that was stopped a moment ago has the time to go. Nil where it answers nobody.
    private func answering(_ target: SplashEngine, than id: String, again: Bool = false) async -> (model: String, active: Int?)? {
        var said: (model: String, active: Int?)?
        for look in 0 ..< 5 {
            if look > 0 { try? await Task.sleep(for: .milliseconds(300)) }
            guard let server = SplashServer.current(target.site), server.own, server.phase == .ready, (server.model == id) == again else { return nil }
            let active = await services.activity(target)
            if active == 0 { return nil }
            said = (server.model, active)
        }
        return said
    }
    /// A model that rests has given its memory back, and another engine may have taken it since: the next message would load it whatever is free. So
    /// that is looked at as before a start. Splash planned with the memory that there was then: with less of it left it is to start again, unless a
    /// chat is at work on it. Neither where it can wake as it is.
    private func woken(_ id: String, _ target: SplashEngine, but chat: OpenChat?, asker: Asker?) async -> (again: SplashEngine?, why: String?) {
        guard await target.rests() else { return (nil, nil) }
        let (ready, why) = await settle(id, target, asker: asker, runs: true)
        if let why { return (nil, why) }
        // Another engine's model takes a little more or less from one moment to the next.
        guard let room = ready.room, room + 2 < target.planned ?? .max, SplashServer.current(target.site)?.own == true,
              terminals.turns.atWork(EngineKind.splash.rawValue, but: chat?.id).isEmpty else { return (nil, nil) }
        return (ready, nil)
    }

    /// What has to be settled before Splash starts with a model: that its draft is here, and that it has room beside what the other engines hold,
    /// which are asked for that now. Why it can't start yet, and else the engine with the memory that it may take. `asker`: who is asked about it.
    /// `runs`: it has a server, which found its draft.
    private func settle(_ id: String, _ target: SplashEngine, asker: Asker?, runs: Bool = false) async -> (SplashEngine, String?) {
        for kind in EngineKind.allCases where kind != .splash {
            let other = engine(kind)
            if other.identity != engine.identity, other.has(.loadUnload), other.local { await list(other, for: tool) }
        }
        var ready = target
        var model = await target.model(id)
        if runs { model.lacks = nil }
        switch SplashRoom.of(model, beside: heldBeside(target)) {
        case .free(let room): ready.room = room; return (ready, nil)
        case .draft(let draft):
            splashDesk.lacks(draft, for: model, asker: asker)
            return (ready, "Splash writes \(id) with a small second model, its draft, which isn’t on this Mac. Get a Model… in the model’s panel has it.")
        case .full(let held):
            if let asker { splashDesk.lacking = .init(model: id, held: held, asker: asker) }
            return (ready, SplashRoom.words(id, held))
        }
    }
    private func heardAsker(_ asker: Asker) -> Asker { Asker.$now.withValue(asker) { self.asker } }

    /// Where a start lacked memory that another engine's models hold: which, as unloading them is the way. Nothing is unloaded by itself.
    private func freeing(_ id: String, _ target: SplashEngine) -> String {
        guard let failure = target.failure(id) else { return "" }
        if let draft = failure.draft { splashDesk.lacks(draft, for: SplashShelf.beside(target.site).first { $0.id == id } ?? SplashModel(id: id)) }
        if failure.kind == "context_budget", let asked = SplashShelf.model(id, target.site)?.context {
            // In whole K, as it is chosen.
            splashDesk.narrow = .init(model: id, asked: asked, fits: failure.fits.map { ($0 >> 10) << 10 }.flatMap { $0 > 0 && $0 < asked ? $0 : nil }, asker: asker)
        }
        guard failure.memory else { return "" }
        let held = heldBeside(target)
        guard !held.isEmpty else { return " Quitting apps you do not need frees memory." }
        splashDesk.lacking = .init(model: id, held: held, asker: asker)
        return " " + SplashRoom.freeing(held)
    }
    /// The context window for a model of Splash's, nil for what Splash gives it by itself. It is given as the model starts: one that runs starts again
    /// with it, and the person is asked first where a chat is at work on it. One that doesn't has it the next time.
    func choose(context: Int?, for id: String) {
        splashDesk.narrow = nil
        guard let target = engine(.splash) as? SplashEngine else { return }
        let tool = tool, asker = asker
        Task {
            await SplashShelf.shared.keep(context: context, for: id, target.site)
            await list(target, for: tool)
            guard let server = SplashServer.current(target.site), server.model == id, server.own else {
                // It was refused with the one before, and starts now.
                return SplashServer.current(target.site) == nil && modelID == id ? start(id, on: target, for: tool, asks: true) : ()
            }
            let working = terminals.turns.atWork(EngineKind.splash.rawValue, but: nil), names = terminals.chats.filter { working.contains($0.id) }.map(\.name)
            let active: (model: String, active: Int?)? = names.isEmpty ? await answering(target, than: id, again: true) : (model: id, active: nil)
            guard let active else { return await restart(id, on: target, for: tool, asker: asker) }
            Asker.$now.withValue(asker) { askSwitch(from: id, to: id, on: target, for: tool, chats: names, active: active.active) }
        }
    }
    /// Starts Splash again with the model that it has. The chats on it learn of the new window as their programs start again, before their next
    /// message (`follow`). One in a terminal goes on with the one it was told, and the bar says that one.
    func restart(_ id: String, on target: SplashEngine, for tool: String, asker: Asker) async {
        let (ready, why) = await settle(id, target, asker: asker)
        guard why == nil else { return }
        if case .failed(let words) = await bring(id, on: ready, for: tool, again: true) { say(words + freeing(id, target), to: asker) }
    }

    /// The person said that these go for Splash's model. Each engine asks first where a reply would stop, and once they are gone the model starts.
    func makeRoom(_ lacking: SplashDesk.Lacking) {
        splashDesk.lacking = nil
        let target = engine(.splash), tool = tool
        for held in lacking.held { toggleLoaded(held.model, on: engine(held.kind), for: tool) }
        splashDesk.clearing = lacking.model
        Task {
            defer { splashDesk.clearing = nil }
            let end = ContinuousClock.now + .seconds(120)
            while ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(300))
                let left = lacking.held.filter { held in catalog(of: engine(held.kind), for: tool).model(held.model)?.loaded == true }
                // Also one that only rests: the person said that it is to have the memory.
                if left.isEmpty { return start(lacking.model, on: target, for: tool, asks: true, wakes: true) }
                // The person kept one after all.
                if unloadRequest == nil, left.allSatisfy({ change(of: $0.model, on: engine($0.kind)) == nil }) { return }
            }
        }
    }
    /// The sheet of models to get, over the window that asked for it.
    func getSplashModels() {
        openPanels?.open = nil
        firstSteps.panels.open = nil
        splashDesk.look()
        splashDesk.shown = asker
    }
    /// Splash's models have changed: its list is asked for again.
    func splashChanged() {
        let target = engine(.splash)
        Task { if target.identity == engine.identity { await refresh() } else { await list(target, for: tool) } }
    }
    /// Delete…, for a model that Splash has installed. One of oMLX's folder is oMLX's.
    func askSplashDelete(_ id: String) {
        guard let target = engine(.splash) as? SplashEngine else { return }
        let asker = asker
        Task {
            guard let model = await SplashShelf.shared.models(target.site).first(where: { $0.id == id }) else { return }
            if model.folder != nil { return say("\(id) lies in oMLX’s folder, and Splash only uses it there. Delete it in oMLX.", to: asker) }
            Asker.$now.withValue(asker) { splashDesk.ask(delete: model) }
        }
    }
    func confirmSplashDelete(_ model: SplashModel, _ asker: Asker) {
        Task { if let why = await splashDesk.delete(model) { say(why, to: asker) } }
    }

    /// The models that the other engines have in memory, as they were listed last.
    func heldBeside(_ target: any Engine) -> [SplashRoom.Held] {
        // A custom endpoint may be the address of one of the others, or of the very Splash that starts again: nothing is counted twice.
        let known = [engine(.omlx).port(), engine(.ollama).port(), (target as? SplashEngine).flatMap { SplashServer.current($0.site)?.port }].compactMap { $0 }
        return EngineKind.allCases.filter { $0 != target.kind }.flatMap { kind in
            let other = engine(kind)
            guard other.has(.loadUnload), other.local, kind != .endpoint || !(other.port().map(known.contains) ?? false) else { return [SplashRoom.Held]() }
            return SplashRoom.held(kind, catalog(of: other, for: tool))
        }
    }
}
