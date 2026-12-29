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
        guard let target = (chat.madeOn ?? runs(chat)) as? SplashEngine else { return nil }
        return { [weak self, weak chat] in
            guard let self, let chat else { return nil }
            return await take(up: Self.model(of: chat), for: chat, on: target)
        }
    }
    /// Splash may be at another port by now, where another program took its own or a server of the person's was used meanwhile. A program that
    /// runs asks at the old one: it starts again, on the same conversation.
    private func follow(_ chat: OpenChat, to target: SplashEngine) async {
        guard let had = chat.splashPort, let now = target.port(), had != now, chat.conversation?.running == true else { return }
        chat.splashPort = nil
        await chat.restartChat()
    }
    /// Why Splash can't take up a model now: another chat is at work on another. Nil where it can, and on any other engine.
    func splashHolds(_ id: String, on target: any Engine, but chat: OpenChat? = nil) -> String? {
        guard target.kind == .splash, let other = others(than: id, but: chat).first else { return nil }
        return "Splash has one model at a time, and \(other.name) is at work on \(Self.model(of: other)). Wait for it, or stop it there."
    }
    private func take(up id: String, for chat: OpenChat, on target: SplashEngine) async -> String? {
        for _ in 0 ..< 3 {
            if await target.stands(id) { await follow(chat, to: target); return nil }
            // The person had it go before its turn, or its program starts beside another chat's reply.
            if let why = splashHolds(id, on: target, but: chat) { return why }
            chat.loads = true
            let outcome = await bring(id, on: target, for: chat.tool)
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
            if case .failed(let words) = await bring(id, on: target, for: tool, wakes: wakes) { say(words + freeing(id, splash), to: asker) }
        }
    }

    /// A chat that starts in a terminal: its harness waits there for its model, and the app starts it once no other chat's reply would end.
    func bringForTerminal(_ chat: OpenChat) {
        guard let target = runs(chat) as? SplashEngine else { return }
        let id = Self.model(of: chat)
        Task { [weak self, weak chat] in
            while let self, let chat, !chat.over {
                guard await !target.stands(id) else { return }
                if others(than: id, but: chat).isEmpty {
                    if let words = await take(up: id, for: chat, on: target) { notice = words }
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Where a start lacked memory that another engine's models hold: which, as unloading them is the way. Nothing is unloaded by itself.
    private func freeing(_ id: String, _ target: SplashEngine) -> String {
        guard let failure = target.failure(id) else { return "" }
        if let draft = failure.draft { splashDesk.lacks(draft, for: SplashShelf.beside(target.site).first { $0.id == id } ?? SplashModel(id: id)) }
        guard failure.memory else { return "" }
        let held = heldBeside(target)
        guard !held.isEmpty else { return " Quitting apps you do not need frees memory." }
        splashDesk.lacking = .init(model: id, held: held, asker: asker)
        return " " + SplashDesk.freeing(held)
    }
    /// The person said that these go for Splash's model. Each engine asks first where a reply would stop, and once they are gone the model starts.
    func makeRoom(_ lacking: SplashDesk.Lacking) {
        splashDesk.lacking = nil
        let target = engine(.splash), tool = tool
        for held in lacking.held { toggleLoaded(held.model, on: engine(held.kind), for: tool) }
        Task {
            let end = ContinuousClock.now + .seconds(120)
            while ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(300))
                let left = lacking.held.filter { held in catalog(of: engine(held.kind), for: tool).model(held.model)?.loaded == true }
                if left.isEmpty { return start(lacking.model, on: target, for: tool, asks: true) }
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
    func heldBeside(_ target: any Engine) -> [SplashDesk.Held] {
        EngineKind.allCases.filter { $0 != target.kind }.flatMap { kind in
            let other = engine(kind)
            return other.has(.loadUnload) ? catalog(of: other, for: tool).models.filter { $0.loaded && !$0.served && !$0.cloud }.map { SplashDesk.Held(kind: kind, model: $0.id) } : []
        }
    }
}
