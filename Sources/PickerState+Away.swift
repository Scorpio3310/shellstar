import Foundation

// Go On Without Me in the window: what the sheet knows of a chat, the chat as its time away sees it and works with it, and
// what the person does with it: Go On, I'm Back and Put Back.

/// `away.json` and what the app knows of it: each conversation's last time away, until the person has gone on with it.
@MainActor final class AwayBook {
    private let file: URL
    private(set) lazy var records: [AwayRecord] = {
        let read = AwayFile.read(file), now = read.map { $0.recovered() }
        // What was on as the app went is over. It is written down so at once, with the hour that is known.
        if now != read { try? AwayFile.write(now, to: file) }
        return now
    }()
    /// Those of the chats that are open here, by the chat.
    private var mine: [UUID: UUID] = [:]

    init(_ file: URL) { self.file = file }

    /// Writes one down, in the place of the conversation's last one. Nothing of it counts when it can't be written.
    func save(_ record: AwayRecord, of chat: OpenChat) throws {
        let next = records.filter { $0.id != record.id && !same($0, record) && $0.id != mine[chat.id] } + [record]
        try AwayFile.write(next, to: file)
        records = next
        mine[chat.id] = record.id
    }
    private func same(_ one: AwayRecord, _ other: AwayRecord) -> Bool {
        one.session != nil && one.session == other.session && one.harness == other.harness && one.folder == other.folder
    }
    /// What is known of a chat that is listed again.
    func record(of chat: OpenChat) -> AwayRecord? {
        if let id = mine[chat.id] { return records.first { $0.id == id } }
        guard let session = chat.conversationID, let found = records.last(where: { $0.session == session && $0.harness == chat.tool && $0.folder == chat.folder }) else { return nil }
        mine[chat.id] = found.id
        return found
    }
    /// The person has gone on with it, or closed it: its line needs not come again.
    func passed(_ chat: OpenChat) { if let record = record(of: chat), record.end != nil { drop(record.id) } }
    /// The same where something that was added is still on: that is remembered until it is put back.
    func goneBy(_ chat: OpenChat) {
        guard let record = record(of: chat), record.end != nil, record.passed != true, let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        records[index].passed = true
        try? AwayFile.write(records, to: file)
    }
    func forget(_ chat: OpenChat) {
        if let record = record(of: chat) { drop(record.id) }
        mine[chat.id] = nil
    }
    private func drop(_ id: UUID) {
        records.removeAll { $0.id == id }
        try? AwayFile.write(records, to: file)
    }
}

extension PickerState {
    // MARK: What the menu says

    /// Why Go On Without Me can't be chosen for a chat now, for the item's second line. Nil when it can.
    func awayRefusal(_ chat: OpenChat) -> String? {
        guard let conversation = chat.conversation, chat.moving == nil else { return "Only in the Chat view" }
        if conversation.folderTrust != nil || conversation.hookTrust != nil { return "Answer what it asks first" }
        guard conversation.busy || !conversation.queued.isEmpty || awayDraft(conversation) else { return "Write first what it should do" }
        return nil
    }
    /// Whether the composer holds something that a chat can go on with: words or files, and no command that opens a panel of the app's.
    private func awayDraft(_ conversation: ChatSessionController) -> Bool {
        guard conversation.editing == nil else { return false }
        let text = conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return !conversation.attachments.isEmpty }
        guard conversation.attachments.isEmpty, let typed = ChatSlashMenu.split(text), let command = conversation.commands.first(where: { $0.named(typed.name) }) else { return true }
        return [.engine, .prompt, .skill].contains(command.kind)
    }
    /// The item in the menus: the sheet, or the end of it.
    func awayAct(_ chat: OpenChat) {
        if let away = chat.away { return away.back() }
        guard awayRefusal(chat) == nil else { return }
        if terminals.shown !== chat { show(chat, focus: true) }
        leavingAlone = chat.id
    }

    // MARK: What the sheet knows

    /// The chat as the sheet shows it. It is asked again while the sheet is open, so that each sentence stays true.
    /// `loose`: what `awayLoose` found.
    func awayFacts(_ chat: OpenChat, answers: Bool?, loose: [NetStray] = [], lid: Bool = BenchMac.lid) -> AwayFacts {
        let conversation = chat.conversation, runs = chat.engine ?? engine, setting = fence(for: chat.folder), keeping = keeping(chat).on(), wanted = network.wanted(chat.id)
        var facts = AwayFacts(project: LooseChats.is(chat.folder) ? nil : chat.name, harness: chat.harness.name, engine: runs.name)
        if let conversation {
            facts.waiting = conversation.queued.count
            facts.draft = awayDraft(conversation) ? OpenChat.firstLine(conversation.draft) ?? conversation.attachments.first?.title ?? "" : nil
            facts.mode = conversation.permissionMode.title
            facts.plan = conversation.permission.told == .plan || conversation.modes.first { $0.id == conversation.permission.rawValue }?.nearest == .plan
            facts.never = conversation.permission == .bypass || conversation.modes.first { $0.id == conversation.permission.rawValue }?.nearest == .bypass
            facts.inFolder = conversation.permission == .inFolder
            let decides = conversation.permission.told == .auto || chat.tool == "hermes" || conversation.modes.first { $0.id == conversation.permission.rawValue }?.nearest == .auto
            facts.edits = conversation.permission.told == .acceptEdits || conversation.modes.first { $0.id == conversation.permission.rawValue }?.nearest == .acceptEdits
            facts.decides = decides && !facts.never ? conversation.permissionMode.note : nil
            facts.agents = conversation.agents.all.contains(where: \.live)
            if let approval = conversation.pendingApproval?.approval {
                facts.doing = .asks(step: approval.summary, allowed: approval.options.contains(.once) && Fence.answersWithoutAsking(approval))
            } else if conversation.pendingQuestion != nil { facts.doing = .asks(step: "", allowed: false) } else if conversation.busy {
                facts.doing = .works
            } else if let held = conversation.held { facts.doing = .waits(String(held.line.dropFirst("Waiting for ".count))) }
        }
        facts.projectUnasked = setting.on && setting.unasked
        facts.kept = keeping
        facts.also = fence(of: chat).also.map { URL(fileURLWithPath: $0).lastPathComponent }
        if facts.also.isEmpty, !keeping { facts.also = setting.also.map { URL(fileURLWithPath: $0).lastPathComponent } }
        facts.unfenceable = keeping ? nil : unfenceable(chat)
        facts.loose = (keeping ? unkept(chat) : loose).map { ChatMarks.shown($0.name) }
        facts.blocked = wanted.blocked
        let passed = stands(chat).filter(\.allowed), wait = wanted.blocked && !network.switches(of: chat.id).blocked ? network.waiting[chat.id] : nil
        // Block Internet shuts the local network with it, unless that was switched on again beside it.
        facts.reach = NetworkWords.block(on: true, wait: nil, place: nil, allowed: passed.count, shares: passed.contains(where: \.shares), lan: wanted.blocked && network.lan(chat.id) == true, harness: chat.tool)
        facts.open = wait != nil
        facts.pending = wait.map { NetworkWords.block(on: false, wait: $0, place: nil, allowed: 0, harness: chat.tool) }
            ?? (wanted.blocked ? network.untold[chat.id].map { NetworkWords.untold(networks.reading, new: $0.new, locked: networks.locked) } : nil)
        facts.offline = Fence.harnesses[chat.tool]?.offline == true
        facts.host = modelElsewhere(chat)
        facts.lid = lid
        facts.mac = laterMac([chat.folder])
        facts.answers = answers
        facts.startable = awayStarts(runs)
        facts.check = check(for: chat.folder)
        facts.runs = conversation?.active == true
        return facts
    }
    private func awayStarts(_ runs: any Engine) -> Bool { runs.has(.start) && services.present(runs) }
    /// Whether the chat's engine answers, asked now.
    func awayAnswers(_ chat: OpenChat) async -> Bool {
        if let awayEngine { return await awayEngine(chat.engine ?? engine) }
        return [.ready, .empty, .loading].contains(await services.health(chat.engine ?? engine))
    }
    /// What a chat that isn't kept left running and that would stay outside once it is: all but its own programs, which end with the
    /// start. Of one that is kept the window knows it already (`unkept`).
    func awayLoose(_ chat: OpenChat) async -> [NetStray] {
        guard !keeping(chat).on() else { return [] }
        return await NetStray.outside([chat.id], folder: true, fenced: { NetworkBlock.sandboxed($0) })[chat.id]?.filter { !$0.counted } ?? []
    }
    /// Ends what still runs outside the chat's folder: the Network page's own Stop, for each of them.
    func awayStopLoose(_ chat: OpenChat, _ loose: [NetStray]) async {
        // The page's Stop is there once the page has looked for the first time.
        if network.stopOutside == nil { await noticeStrays() }
        for stray in unkept(chat) + loose { network.stopOutside?(chat.id, stray.id) }
    }

    // MARK: Go On

    /// Makes the chat's time away of what the sheet says. Nothing has begun yet (`AwayRunner.begin`).
    func away(_ chat: OpenChat, _ limits: AwayLimits, until: Date) -> AwayRunner? {
        guard chat.away == nil, let conversation = chat.conversation else { return nil }
        let runs = chat.engine ?? engine, now = laterMoment(), kept = keeping(chat).on()
        var limits = limits
        // By no path: Plan would let through what nobody accepted, and what can't be kept can't go unasked.
        if AwayRule.plan.holds, awayFacts(chat, answers: true).stays != nil { limits.unasked = false }
        var record = AwayRecord(folder: chat.folder, harness: chat.tool, session: chat.conversationID, since: now.date, until: until, before: conversation.permission.rawValue,
                                limits: limits, seen: now.date)
        // What an earlier time away has added and nobody has put back since was not the person's either.
        let last = aways.record(of: chat).flatMap { awayStill(chat, $0) == nil ? nil : $0 }
        let fence = last?.fenced == true && chat.fenceChoice?.on == true
        record.fenced = limits.unasked && !kept || fence
        record.apart = fence ? last?.apart == true : chat.fenceChoice?.on == false
        record.blocked = network.wanted(chat.id).blocked ? last?.blocked == true : limits.blocked
        let window = AwayWindowChat(self, chat, limits)
        let port = AwayRunner.Port(
            answers: { [weak self, weak chat] in
                guard let self, let chat else { return false }
                return await self.awayAnswers(chat)
            },
            mac: { [weak self, folder = chat.folder] in self?.laterMac([folder]) ?? LaterMac() },
            save: { [weak self, weak chat] record in
                guard let self, let chat else { return }
                try self.aways.save(record, of: chat)
            },
            hold: { [weak self, weak chat] on in
                guard let self, let chat else { return false }
                return self.awayHold(chat, on ? window.runner : nil)
            },
            over: { [weak self, weak chat] record, sight in if let self, let chat { self.awayOver(chat, record, sight) } },
            moment: { [weak self] in self?.laterMoment() ?? LaterMoment.now() },
            pause: awayPause)
        // Codex with Block Internet is kept to its folder whatever anybody chose.
        let runner = AwayRunner(record, chat: window, harness: chat.harness.name, engine: runs.name, kept: limits.unasked || kept || Self.alwaysKept(chat.tool, NetSwitches(blocked: limits.blocked)), port: port)
        window.runner = runner
        return runner
    }
    /// The Mac stays awake for the chat and it calls nobody, or no longer. What its conversation has to ask before a message goes
    /// with it.
    private func awayHold(_ chat: OpenChat, _ runner: AwayRunner?) -> Bool {
        let conversation = chat.conversation
        if let runner {
            chat.stopGoingBack()
            chat.choseMode = false
            chat.modeBefore = ChatPermission(rawValue: runner.record.before)
            conversation?.mayStart = { [weak runner] in await runner?.beforeMessage() }
            conversation?.staysAfterFailure = { AwayRule.queue.holds }
            conversation?.tellsAlone = true
        } else {
            conversation?.mayStart = nil
            conversation?.staysAfterFailure = nil
            conversation?.tellsAlone = false
            conversation?.untell()
        }
        let awake = terminals.leaveAlone(chat, runner)
        // At its end too: from then on the mode that shows is the one to come back in.
        Task { await remember() }
        return awake
    }
    /// The trials that need no chat, before the sheet closes over a turn that runs: whether this Mac can hold what is switched on at all.
    func awayTrials(_ chat: OpenChat, _ limits: AwayLimits) async -> AwayEnd? {
        if limits.unasked, !keeping(chat).on(), await Fence.selfTest(harness: chat.tool) != .held { return .unkept(chat.name) }
        if limits.blocked, await NetworkBlock.ready() != nil { return .online }
        return nil
    }

    /// Add Check… in the sheet: the project's own sheet for it, and this one comes back once that has closed.
    func awayCheck(_ chat: OpenChat) {
        Task {
            // This sheet closes first: a window has one sheet at a time.
            try? await Task.sleep(for: .milliseconds(50))
            guard terminals.chats.contains(where: { $0 === chat }) else { return }
            awayWaits = chat.id
            showCheck(chat.folder)
        }
    }
    func awayBack() {
        guard let id = awayWaits else { return }
        awayWaits = nil
        if let chat = terminals.chats.first(where: { $0.id == id }), awayRefusal(chat) == nil { leavingAlone = id }
    }

    // MARK: The end

    /// A mode chosen by hand ends a time away, and stays: the one from before doesn't come after it, unless this one is refused.
    func choose(_ mode: ChatPermission, for conversation: ChatSessionController) async {
        let chat = chat(of: conversation)
        await chat?.away?.ends()
        let before = chat?.stopGoingBack()
        chat?.choseMode = true
        let chosen = await conversation.asked {
            // A harness with modes of its own is put in one by its id; the others take the app's permission.
            // The app's own mode is the app's to set.
            if conversation.modes.isEmpty || mode == .inFolder { try await conversation.setPermission(mode) } else { try await conversation.setMode(mode.rawValue) }
        }
        if !chosen, let before, chat?.away == nil { chat?.goBack(to: before) }
    }

    /// Of two modes the one that goes less far without asking. Don't Ask in This Folder stands between Accept Edits, which asks before each
    /// command, and the modes in which the harness decides or nothing asks; one that the app doesn't know goes furthest.
    static func stricter(_ one: ChatPermission, _ other: ChatPermission, in modes: [ChatModeOption], harness: String) -> ChatPermission {
        func reach(_ mode: ChatPermission) -> Double {
            if mode == .inFolder { return AcpHarness.reaches.firstIndex(of: .acceptEdits).map { Double($0) + 0.5 } ?? .infinity }
            return AcpHarness.reach(mode, in: modes, harness: harness).map(Double.init) ?? .infinity
        }
        return reach(one) <= reach(other) ? one : other
    }
    /// The mode that is kept with a chat for the next start.
    func keptMode(_ chat: OpenChat) -> ChatPermission? {
        guard let conversation = chat.conversation else { return nil }
        guard AwayRule.mode.holds, let before = chat.modeBefore else { return conversation.permission }
        return AwayRule.stricter.holds ? Self.stricter(before, conversation.permission, in: conversation.modes, harness: chat.tool) : before
    }

    /// The chat's line, and the one call.
    private func awayOver(_ chat: OpenChat, _ record: AwayRecord, _ sight: AwaySight) {
        guard let end = record.end, terminals.chats.contains(where: { $0 === chat }) else { return }
        if let words = AwayWords.line(record) ?? (awayStill(chat, record) == nil ? nil : "") { chat.conversation?.note(away: record, words) } else { aways.passed(chat) }
        AwaySheet.say(AwayWords.line(record) ?? "")
        guard end.calls else { return }
        let name = chat.harness.name, said = AwayWords.line(record) == nil ? "" : end.words()
        let call: ChatCall = switch end {
        case .done(.none), .done(.passed): ChatCall(headline: "\(name) is done", text: end == .done(.none) ? "" : said)
        case .done: ChatCall(headline: "\(name) is done", text: said, stopped: true)
        case .asks: { if case .waiting(let call)? = chat.activity { call.said(of: name) } else { ChatCall().said(of: name) } }()
        default: ChatCall(headline: "\(name) stopped", text: said, stopped: true)
        }
        terminals.call(chat, call)
    }
    /// The person goes on with it: its line needs not come again.
    func awayPassed(_ chat: OpenChat) {
        guard let record = aways.record(of: chat), record.end != nil else { return }
        if awayStill(chat, record) == nil { aways.passed(chat) } else { aways.goneBy(chat) }
    }
    /// What of the limits that were added is still on, as the line says it. Nil once it was put back, or switched off by hand.
    func awayStill(_ chat: OpenChat, _ record: AwayRecord) -> String? {
        guard chat.away == nil else { return nil }
        return AwayWords.still(kept: record.fenced && chat.fenceChoice?.on == true ? chat.name : nil, blocked: record.blocked && network.wanted(chat.id).blocked, after: record.end)
    }
    /// Put Back on the line: what was added for the time away, and nothing else. It counts from a start, before the next message or at the
    /// turn's end.
    func awayPutBack(_ chat: OpenChat, _ record: AwayRecord) {
        guard awayStill(chat, record) != nil, let conversation = chat.conversation else { return }
        let fenced = record.fenced && chat.fenceChoice?.on == true, blocked = record.blocked && network.wanted(chat.id).blocked
        awayPutting[chat.id]?.cancel()
        awayPutting[chat.id] = Task { [weak self, weak chat, weak conversation] in
            for await replies in Observations({ [weak chat] in chat?.replying ?? false }) where !replies { break }
            guard !Task.isCancelled, let self, let chat, let conversation, chat.away == nil, chat.conversation === conversation else { return }
            // The person may have switched one of them meanwhile.
            guard fenced && chat.fenceChoice?.on == true || blocked && network.wanted(chat.id).blocked else { return }
            if fenced {
                // Said as off, and not as nothing: the app's record of the conversation has it as kept, and would keep it again.
                chat.fenceChoice = Fence.Setting(on: false)
                conversation.asksAgain()
            }
            var switches = network.wanted(chat.id)
            if blocked { switches.blocked = false }
            // Its own mode begins with this start: the one that was still on its way, or after a crash, which left the stricter one, by this hand
            // and no sooner.
            if let before = chat.stopGoingBack() ?? (record.end == .closed && !chat.choseMode ? ChatPermission(rawValue: record.before) : nil) { conversation.begins(in: before) }
            await putBack(chat, switches)
            // The record has it now. From here on the chat is as its project says again, as before.
            if fenced, !record.apart, chat.fenceChoice == Fence.Setting(on: false) { chat.fenceChoice = nil }
            aways.passed(chat)
        }
    }
    /// The app quits: whatever is on its own ends with it, and is written down so.
    func closeAways() { for chat in terminals.chats { chat.away?.close() } }
    /// What to ask before a quit, while a chat is on its own.
    func awayQuit() -> String? {
        let alone = terminals.chats.filter { $0.away != nil }
        guard let first = alone.first, let away = first.away else { return nil }
        guard alone.count == 1 else { return "Quit? \(alone.count) chats are on their own, and stop." }
        return "Quit? “\(SidebarWords.title(first))” is on its own until \(LaterClock().time(away.until)), and stops."
    }
    /// A chat from the last time the app ran: what became of it then stands under its last turn again.
    func awayRevive(_ chat: OpenChat) {
        guard let conversation = chat.conversation, let record = aways.record(of: chat), let words = (record.passed == true ? nil : AwayWords.line(record)) ?? (awayStill(chat, record) == nil ? nil : "") else { return }
        conversation.note(away: record, words)
    }
}

/// A chat in the window, as its time away sees it and works with it.
@MainActor final class AwayWindowChat: AwayChat {
    private weak var state: PickerState?
    private weak var chat: OpenChat?
    weak var runner: AwayRunner?
    private let limits: AwayLimits
    /// Which turn is the first of this time away: the one that runs, or the next.
    private let first: Int
    private var conversation: ChatSessionController? { chat?.conversation }

    init(_ state: PickerState, _ chat: OpenChat, _ limits: AwayLimits) {
        self.state = state
        self.chat = chat
        self.limits = limits
        first = chat.conversation.map { max(0, $0.turns.count - ($0.busy ? 1 : 0)) } ?? 0
    }

    var session: String? { chat?.conversationID }
    var turns: Int { conversation?.turns.count ?? 0 }
    var waiting: Int { conversation?.queued.count { !$0.kept } ?? 0 }
    /// The program that runs was started without what is switched on, or none runs that a proof could be asked of.
    var owes: Bool {
        guard let state, let chat else { return false }
        guard limits.unasked || limits.blocked else { return false }
        guard conversation?.active == true else { return true }
        return limits.unasked && !(chat.fence.map { $0.on && !$0.over } ?? false) || limits.blocked && !state.network.switches(of: chat.id).blocked
    }

    var starting: Bool { conversation.map { $0.status == .starting && !$0.opening && $0.held == nil } ?? false }

    func sight(after turns: Int?) -> AwaySight {
        let newest = conversation?.turns.count ?? 0
        var sight = LaterWindowChat.sight(state, chat, after: turns ?? max(0, newest - 1))
        guard let state, let chat, let conversation else { return AwaySight(sight) }
        // One that is not to be kept to its folder has no proof of that. Off the internet it is held by the network's sandbox alone.
        if chat.fence?.run == nil {
            let there = conversation.active && chat.fence?.over != true
            sight.blocked = !limits.blocked || there && state.awayShut(chat)
            sight.proof = !there || limits.blocked && !sight.blocked ? .nothing : .holds
        }
        sight.because = because(state, chat, conversation)
        sight.look(conversation, from: first)
        let card = conversation.pendingApproval, turn = conversation.turns.last
        var lost = false, problem: String?
        if case .error(let words)? = turn?.stop {
            let said = words.flatMap { TurnError.describe($0) } ?? ""
            lost = TurnError.cause(of: said) == .connection && !(words.map(ChatProblem.signsIn) ?? false)
        }
        if let found = ChatProblem.of(turn?.stop) { problem = found.title(chat.harness.name, engine: (chat.engine ?? state.engine).name) }
        let over = if case .ended = conversation.phase { true } else { false }
        let retries = if turn?.stop == nil, case .notice(let note)? = turn?.items.last?.content { note.retry != nil && note.level != .error } else { false }
        var seen = AwaySight(sight, allowed: card.map { $0.approval.options.contains(.once) && Fence.answersWithoutAsking($0.approval) } ?? false,
                         agents: conversation.agents.all.contains(where: \.live), agentAsks: card.map { card in turn?.items.first { $0.id == card.id }?.parent != nil } ?? false,
                         lost: lost, retries: retries, over: over, problem: problem)
        // In a turn that runs only what is to be read after its step goes before the app's word: the rest is for its end, as the person chose.
        seen.waits = conversation.queued.contains { turn?.stop == nil ? $0.next : !$0.kept && !$0.own }
        // Its fence was tried and held: then it is something else that ended the start.
        if case .ended(.some) = conversation.phase { seen.failed = chat.fence?.run?.asked.map { Fence.tried($0) == true } ?? true }
        return seen
    }
    /// "vite runs outside its folder": why it had to ask, although it was not to.
    private func because(_ state: PickerState, _ chat: OpenChat, _ conversation: ChatSessionController) -> String? {
        guard limits.unasked, conversation.permission == .inFolder, let card = conversation.pendingApproval?.approval, Fence.answersWithoutAsking(card), let why = state.whyLoose(chat) else { return nil }
        let loose = state.unkept(chat)
        return loose.isEmpty ? why : (loose.count == 1 ? "\(ChatMarks.shown(loose[0].name)) runs" : "\(loose.count) programs run") + " outside its folder"
    }
    /// Whether macOS keeps the chat's harness off the internet, where there is no fence to say which process that is: the launcher and
    /// the person's shell stay outside, and what they start in the sandbox is the harness.
    static func shut(_ chat: OpenChat) -> Bool {
        guard let leader = chat.process else { return false }
        return ProcessTree.members(of: leader.pid, in: ProcessTree.table()).contains { NetworkBlock.fenced($0.pid) }
    }

    func cut() async { await conversation?.cut() }

    func limit() async -> AwayEnd? {
        guard let state, let chat, let conversation else { return .person }
        var switches = state.network.wanted(chat.id)
        if limits.blocked { switches.blocked = true }
        if let words = await state.startProblem(chat.tool, switches, chat.engine ?? state.engine, state.modelNames(chat), for: chat, going: conversation.fresh ? nil : conversation.session) {
            conversation.note(words)
            return limits.blocked ? .online : .unsent("it could not be started")
        }
        guard runner?.on == true, chat.conversation === conversation else { return .person }
        let adds = limits.unasked && !state.keeping(chat).on(), project = state.fence(for: chat.folder)
        // Kept for this chat alone, and asking: not asking is for now, and nothing that a later start could take up.
        if adds { chat.fenceChoice = Fence.Setting(on: true, also: project.also) }
        if limits.unasked { conversation.unaskFromNextStart() }
        state.shut(chat, switches, adds ? "Keep to This Folder" : "Block Internet", keepsQueue: true)
        await state.shutting[chat.id]?.value
        if chat.conversation === conversation, !conversation.active { conversation.begin() }
        return nil
    }
    func unask() async {
        guard let conversation else { return }
        guard limits.unasked else { return conversation.asksAgain() }
        guard conversation.permission != .inFolder else { return }
        try? await conversation.setPermission(.inFolder)
        // The person came back while its harness was being told.
        if runner?.on != true { backToMode() }
    }

    func say(_ word: AwayWord) async -> Bool {
        guard let conversation else { return false }
        switch word {
        case .begin:
            if conversation.queued.isEmpty {
                let text = conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines), files = conversation.attachments
                guard !text.isEmpty || !files.isEmpty else { return false }
                conversation.queued.append(ChatQueuedMessage(text: text, attachments: files))
                conversation.draft = ""
                conversation.attachments = []
            }
            conversation.revive()
            for index in conversation.queued.indices { conversation.queued[index].kept = false }
            // It waits for another chat: that one's end sends it.
            guard conversation.held == nil else { return true }
            conversation.sends += 1
            if conversation.line?.enter(conversation) ?? true { conversation.goOn() }
            return true
        // Its harness did not start for the message that stands there: that one is what it is to go on with.
        case .goOn where conversation.way?.failed != nil, .again where conversation.way?.failed != nil:
            conversation.tryAgain()
            return true
        case .goOn: return await send(AwayWords.goOn, [], conversation)
        case .seen: return await send(AwayWords.again, [], conversation)
        case .tell(let line):
            chat?.startsAfresh()
            return await conversation.tellAlone(line)
        case .again:
            guard let turn = conversation.turns.last, let asked = conversation.prompt(of: turn.id), Self.bare(turn) else { return await send(AwayWords.goOn, [], conversation) }
            return await send(asked.text, asked.attachments, conversation)
        }
    }
    private func send(_ text: String, _ files: [ChatAttachment], _ conversation: ChatSessionController) async -> Bool {
        do { try await conversation.send(text, attachments: files) } catch { return false }
        return true
    }
    /// Whether the harness had done nothing yet for the turn's message.
    static func bare(_ turn: ChatTurn) -> Bool {
        turn.items.allSatisfy { item in
            switch item.content {
            case .user, .notice: true
            case .assistant(let text): text.text.allSatisfy(\.isWhitespace) || turn.stop.map { if case .error(let why?) = $0 { why.contains(text.text) || text.text.contains(why) } else { false } } ?? false
            default: false
            }
        }
    }

    func keepQueue() { if AwayRule.kept.holds { conversation?.keepQueue() } }
    func letGo() { conversation?.letGo() }
    func halt() async {
        guard let conversation, conversation.active, conversation.busy else { return }
        await conversation.stop()
        // A card that came in this moment goes with the turn, and calls nobody: the chat has one call, and that is its end.
        let clock = ContinuousClock(), limit = clock.now + .seconds(10)
        while conversation.busy, conversation.active, clock.now < limit { try? await Task.sleep(for: .milliseconds(20)) }
    }
    func quit() async {
        guard let chat else { return }
        await chat.conversation?.end()
        _ = await LaterWindowChat.sweep(chat.id)
    }

    func backToMode() {
        guard let chat, let conversation, let before = runner.map({ ChatPermission(rawValue: $0.record.before) }) else { return }
        if !AwayRule.limits.holds { chat.fenceChoice = nil }
        // What is written down for a crash is never looser than what its composer says.
        if AwayRule.shown.holds { chat.modeBefore = nil }
        // One that didn't ask in its folder, and was to ask while nobody was there.
        let asked = !limits.unasked && before == .inFolder && conversation.permission == .ask
        // Another mode than its own was chosen meanwhile, by hand or by the harness: that one stays.
        guard AwayRule.mode.holds, asked || limits.unasked && conversation.permission == .inFolder && before != .inFolder else { return }
        // Asking comes first, and at once. It is what the harness was told all the while.
        conversation.asksAgain()
        if before != .ask { chat.goBack(to: before) }
    }
}
