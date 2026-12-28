import Foundation

/// What a chat in the Chat view shows: its session and its turns, as the engine's events add up to them.
///
/// The rules, which hold for every engine:
/// - Pieces of the model's text add to the open item. The whole message, once it comes, replaces what the pieces
///   added up to, and an item that is whole takes no more pieces.
/// - A tool call's input is the program's text and is not read here. Input that the stream cut off, or that is not
///   a JSON object, makes an incomplete call.
/// - A turn ends with its stop's reason. What was still open in it ends too: text stops coming, calls that had not
///   finished are cancelled, and so are approvals and questions nobody answered.
/// - An event never fails: one about an item the transcript does not know starts that item, and one that does not fit
///   the item it names is passed over.
struct ChatTranscript: Equatable, Sendable {
    var session: ChatSession
    private(set) var turns: [ChatTurn] = []
    /// The newest usage the program gave, for the status bar.
    private(set) var usage: ChatUsage?
    /// What the conversation is made of since it began or was last compacted, kept up item by item as they come.
    private(set) var weight = ContextWeight()
    /// How many times it was compacted in this run.
    private(set) var compactions = 0
    /// The commands the harness offers, as it said them last (`ChatEvent.commands`).
    private(set) var commands: [ChatCommand] = []
    /// The conversation's name, once the harness has given it one (`ChatEvent.title`).
    private(set) var title: String?
    /// Where each item is, by its id: items are only ever added, so a place stays right.
    private var places: [String: Place] = [:]
    /// The program said that it waits to try a request again, and nothing has come since.
    private var retrying = false
    /// The agents the open turn waits for, while nothing else of it is at work (`ChatEvent.crew`).
    private(set) var crew: ChatCrew?
    /// The agents the model set to work in this run, as the engine tells of each (`ChatEvent.agent`).
    private(set) var agents = ChatAgents()
    /// The person stopped the open turn, which has not ended yet.
    private var stopping = false
    private var notes = 0
    private struct Place: Equatable, Sendable {
        var turn: Int
        var item: Int
    }

    init(session: ChatSession) { self.session = session }
    /// One turn of its own, made of what an agent did in another conversation (`AgentWork`).
    init(session: ChatSession, turn: ChatTurn) {
        self.session = session
        turns = [turn]
        for (place, item) in turn.items.enumerated() { places[item.id] = Place(turn: 0, item: place) }
    }

    /// The turn that runs, if one does.
    var openTurn: ChatTurn? { turns.last.flatMap { $0.open ? $0 : nil } }
    func item(_ id: String) -> ChatItem? { places[id].map { turns[$0.turn].items[$0.item] } }
    /// The approval the person is asked for first, while one waits.
    var pendingApproval: (id: String, approval: ChatApproval)? {
        for item in openTurn?.items ?? [] { if case .approval(let approval) = item.content, approval.pending { return (item.id, approval) } }
        return nil
    }
    var pendingQuestion: (id: String, question: ChatQuestion)? {
        for item in openTurn?.items ?? [] { if case .question(let question) = item.content, question.pending { return (item.id, question) } }
        return nil
    }
    /// The newest plan of the main conversation.
    var plan: [ChatTodo]? {
        for turn in turns.reversed() {
            for item in turn.items.reversed() where item.parent == nil { if case .plan(let todos) = item.content { return todos } }
        }
        return nil
    }

    mutating func apply(_ event: ChatEvent) {
        guard !session.ended else { return }
        apply(event, parent: nil)
        settle()
    }

    private mutating func apply(_ event: ChatEvent, parent: String?) {
        if parent == nil { _ = agents.hear(event) }
        switch event {
        case .session(let id, let model, let permission):
            guard parent == nil else { return }
            if let id { session.id = id }
            if let model { session.model = model }
            if let permission { session.permission = permission }
            if session.status == .starting { session.status = .idle }
        case .ended(let error):
            guard parent == nil else { return }
            let stop: ChatTurn.Stop = error.map { .error($0) } ?? .cancelled
            if openTurn != nil { close(stop) }
            // What ran on went with its program, which ends what it started. One that ended by itself may have left it.
            for turn in turns.indices {
                for item in turns[turn].items.indices { turns[turn].items[item].content.changeTool { if $0.status == .runsOn { $0.status = error == nil ? .cancelled : .ranOn } } }
            }
            session.status = .ended(error: error)
        case .turnStarted(let id):
            guard parent == nil, openTurn?.id != id else { return }
            // The program has moved on without saying how the last one ended.
            if openTurn != nil { close(.endTurn) }
            turns.append(ChatTurn(id: unique(turn: id)))
        case .turnEnded(let stop, let usage):
            guard parent == nil else { return }
            if let usage { self.usage = usage }
            guard openTurn != nil else { return }
            if let usage { turns[turns.count - 1].usage = usage }
            close(stop)
        case .crew(let news):
            guard parent == nil else { return }
            crew = openTurn == nil ? nil : news
        case .time(let date):
            guard parent == nil, !turns.isEmpty else { return }
            let last = turns.count - 1
            if turns[last].began == nil { turns[last].began = date }
            turns[last].ended = max(turns[last].ended ?? date, date)
        case .usage(let usage):
            guard parent == nil else { return }
            self.usage = usage
            if openTurn != nil { turns[turns.count - 1].usage = usage }
        case .turnDiff(let diffs):
            guard parent == nil, !turns.isEmpty else { return }
            turns[turns.count - 1].diffs = diffs
        case .commands(let list):
            guard parent == nil else { return }
            commands = list
        case .title(let name):
            guard parent == nil else { return }
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { title = name }
        case .cleared(let id):
            guard parent == nil else { return }
            turns = []
            places = [:]
            crew = nil
            retrying = false
            usage = nil
            weight = ContextWeight()
            if let id { session.id = id }

        case .user(let id, let message):
            put(id, parent: parent, .user(message)) { content in
                guard case .user = content else { return }
                content = .user(message)
            }
        case .textDelta(let id, let text):
            retrying = false
            put(id, parent: parent, .assistant(ChatText(text: text, streaming: true))) { content in
                content.changeText { if $0.streaming { $0.text += text } }
            }
        case .text(let id, let text):
            retrying = false
            put(id, parent: parent, .assistant(ChatText(text: text, streaming: false))) { content in
                content.changeText { $0 = ChatText(text: text, streaming: false) }
            }
        case .thinkingDelta(let id, let text):
            retrying = false
            put(id, parent: parent, .thinking(ChatThinking(text: text, streaming: true))) { content in
                content.changeThinking { if $0.streaming { $0.text += text } }
            }
        case .thinkingSummaryDelta(let id, let text):
            retrying = false
            put(id, parent: parent, .thinking(ChatThinking(text: "", summary: text, streaming: true))) { content in
                content.changeThinking { if $0.streaming { $0.summary = ($0.summary ?? "") + text } }
            }
        case .thinking(let id, let text, let summary):
            put(id, parent: parent, .thinking(ChatThinking(text: text, summary: summary, streaming: false))) { content in
                content.changeThinking { $0 = ChatThinking(text: text, summary: summary ?? $0.summary, streaming: false) }
            }
        case .messageStopped:
            guard openTurn != nil else { return }
            let last = turns.count - 1
            for index in turns[last].items.indices where turns[last].items[index].parent == parent {
                weigh(last, index) {
                    $0.changeText { $0.streaming = false }
                    $0.changeThinking { $0.streaming = false }
                    $0.changeTool { if $0.inputState == .streaming { $0.inputState = .incomplete } }
                }
            }

        case .toolStarted(let id, let name, let kind, let title):
            retrying = false
            put(id, parent: parent, .tool(ChatToolCall(name: name, kind: kind, title: title))) { content in
                content.changeTool { call in
                    if !name.isEmpty { call.name = name }
                    call.kind = kind
                    if !title.isEmpty { call.title = title }
                }
            }
        case .toolInputDelta(let id, let text):
            retrying = false
            put(id, parent: parent, .tool(ChatToolCall(name: "", kind: .other, title: "", input: text))) { content in
                content.changeTool { if $0.inputState == .streaming { $0.input += text } }
            }
        case .toolInput(let id, let input):
            var made = ChatToolCall(name: "", kind: .other, title: "", input: input ?? "")
            made.settleInput()
            put(id, parent: parent, .tool(made)) { content in
                content.changeTool { call in
                    // The input in pieces ends once. The whole input, which the program sends as the message ends, is
                    // the one that counts.
                    guard input != nil || call.inputState == .streaming else { return }
                    if let input { call.input = input }
                    call.settleInput()
                }
            }
        case .toolUpdated(let id, let update):
            let halted = update.status == .failed && halts(id)
            var made = ChatToolCall(name: "", kind: update.kind ?? .other, title: update.title ?? "")
            made.change(update)
            put(id, parent: parent, .tool(made)) { content in
                content.changeTool { $0.change(update) }
            }
            if halted { halt(id) }
        case .toolOutputDelta(let id, let text):
            retrying = false
            put(id, parent: parent, .tool(ChatToolCall(name: "", kind: .other, title: "", inputState: .incomplete, status: .running))) { content in
                content.changeTool { call in
                    call.append(output: text)
                    if call.status == .pending { (call.status, call.unanswered) = (.running, false) }
                }
            }
        case .toolFinished(let id, let output, let failed):
            if failed { left(id) }
            let halted = failed && halts(id)
            var made = ChatToolCall(name: "", kind: .other, title: "", inputState: .incomplete, status: failed ? .failed : .done)
            made.output = output ?? ""
            made.trimOutput()
            put(id, parent: parent, .tool(made)) { content in
                content.changeTool { call in
                    if let output { call.take(output: output) }
                    if call.inputState == .streaming { call.settleInput() }
                    call.status = call.stopped ? .cancelled : failed ? .failed : .done
                    if !failed { call.unanswered = false }
                }
            }
            if failed { refused(id) }
            if halted { halt(id) }

        case .plan(let id, let todos):
            put(id, parent: parent, .plan(todos)) { content in
                guard case .plan = content else { return }
                content = .plan(todos)
            }
        case .approval(let id, let approval):
            put(id, parent: parent, .approval(approval)) { content in
                guard case .approval = content else { return }
                content = .approval(approval)
            }
        case .approvalResolved(let id, let resolution):
            change(id) { content in
                guard case .approval(var approval) = content, approval.pending else { return }
                approval.resolution = resolution
                content = .approval(approval)
            }
            if case .approval(let approval)? = item(id)?.content, let tool = approval.tool {
                left(tool)
                refused(tool)
            }
        case .question(let id, let question):
            put(id, parent: parent, .question(question)) { content in
                guard case .question = content else { return }
                content = .question(question)
            }
        case .questionResolved(let id, let resolution):
            change(id) { content in
                guard case .question(var question) = content, question.pending else { return }
                question.resolution = resolution
                content = .question(question)
            }
        case .notice(let id, let note):
            if note.retry != nil, openTurn != nil { retrying = true }
            let id = id ?? unique(note: "note")
            // A note does not begin a turn: one between turns goes with the turn before.
            put(id, parent: parent, .notice(note), opens: false) { content in
                guard case .notice = content else { return }
                content = .notice(note)
            }
        case .compaction(let id, let compaction):
            let finished = if case .compaction(let before)? = item(id)?.content { before.done } else { false }
            put(id, parent: parent, .compaction(compaction), opens: false) { content in
                guard case .compaction = content else { return }
                content = .compaction(compaction)
            }
            // What the conversation took before it was compacted is no more: the count is the one the program says next
            // (as the engines say it after the compaction where they know it), and unknown until then.
            if parent == nil, compaction.came, !finished {
                var counted = usage ?? ChatUsage()
                counted.context = nil
                usage = counted
                weight = ContextWeight()
                compactions += 1
            }
        case .child(let of, let inner):
            apply(inner, parent: of)
        // Heard above, for the chat alone (`ChatFollowing`), or an agent's own.
        case .agent, .unread, .unfollowed, .work:
            break
        case .unsaid(let id, _, _):
            guard let place = places[id], case .user = turns[place.turn].items[place.item].content else { return }
            turns[place.turn].items.remove(at: place.item)
            for (at, item) in turns[place.turn].items.enumerated() { places[item.id] = Place(turn: place.turn, item: at) }
            places[id] = nil
            weight = .of(turns, harness: session.harness)
        }
    }

    /// Changes the item `id`, or adds `fresh` as a new one. A new item goes into the open turn; `opens` says whether
    /// it may begin a turn when none is open, or else goes with the last one.
    private mutating func put(_ id: String, parent: String?, _ fresh: ChatItem.Content, opens: Bool = true,
                              _ change: (inout ChatItem.Content) -> Void) {
        if places[id] != nil { self.change(id, change); return }
        if openTurn == nil && (opens || turns.isEmpty) {
            turns.append(ChatTurn(id: unique(turn: "turn-\(turns.count + 1)"), stop: opens ? nil : .endTurn))
        }
        let turn = turns.count - 1
        places[id] = Place(turn: turn, item: turns[turn].items.count)
        let item = ChatItem(id: id, content: fresh, parent: parent)
        turns[turn].items.append(item)
        weight += ContextWeight(item, harness: session.harness)
    }
    /// What the refs in a browser call's input are called.
    mutating func name(_ id: String, _ names: [String: String]) {
        change(id) { $0.changeTool { $0.names.merge(names) { _, new in new } } }
    }
    private mutating func change(_ id: String, _ change: (inout ChatItem.Content) -> Void) {
        guard let place = places[id] else { return }
        let before = ContextWeight(turns[place.turn].items[place.item], harness: session.harness)
        change(&turns[place.turn].items[place.item].content)
        weight += ContextWeight(turns[place.turn].items[place.item], harness: session.harness) - before
    }
    /// The same for an item that may be whole with it. One that was whole weighs what it did.
    private mutating func weigh(_ turn: Int, _ item: Int, _ change: (inout ChatItem.Content) -> Void) {
        guard ContextWeight.comes(turns[turn].items[item]) else { return change(&turns[turn].items[item].content) }
        let before = ContextWeight(turns[turn].items[item], harness: session.harness)
        change(&turns[turn].items[item].content)
        weight += ContextWeight(turns[turn].items[item], harness: session.harness) - before
    }

    /// The person stops the turn: what fails in it from now on is what that ended.
    mutating func stop() { stopping = openTurn != nil }

    /// Whether a failure said of the call now comes of the person's Stop: most harnesses give a call that it ended back as one that
    /// failed, before the turn's end or only after it, and Hermes Agent may tell of the call itself only then. One that had failed
    /// before has failed.
    private func halts(_ tool: String) -> Bool {
        guard let place = places[tool], case .tool(let call) = turns[place.turn].items[place.item].content else { return stopping }
        return call.status != .failed && (stopping || turns[place.turn].stop == .cancelled && call.status == .cancelled)
    }
    private mutating func halt(_ tool: String) { change(tool) { $0.changeTool { if $0.status == .failed, !$0.denied { $0.status = .cancelled } } } }

    /// A call that waited for an answer nobody gave never ran, whatever the harness makes of it. One that goes on after all, as
    /// when a rule of the harness's lets it through, has run (`ChatToolCall.change`).
    private mutating func left(_ tool: String) {
        guard let place = places[tool], case .tool(let call) = turns[place.turn].items[place.item].content, call.status == .pending else { return }
        let asked = turns[place.turn].items.compactMap { item -> ChatApproval? in
            guard case .approval(let approval) = item.content, approval.tool == tool else { return nil }
            return approval
        }
        guard !asked.isEmpty, asked.allSatisfy({ !$0.runs && ($0.pending || $0.resolution == .cancelled) }) else { return }
        change(tool) { $0.changeTool { $0.unanswered = true } }
    }

    /// A call that failed after the person was asked about it: one they said no to was denied, and one whose question
    /// went unanswered because the turn was stopped was stopped. The harness gives both back as failures.
    private mutating func refused(_ tool: String) {
        guard let place = places[tool], case .tool(let call) = turns[place.turn].items[place.item].content,
              call.status == .failed else { return }
        let asked = turns[place.turn].items.lazy.compactMap { item -> ChatApproval? in
            guard case .approval(let approval) = item.content, approval.tool == tool else { return nil }
            return approval
        }.last
        switch asked?.resolution {
        case .chosen(.deny)?: change(tool) { $0.changeTool { $0.denied = true } }
        case .cancelled?: change(tool) { $0.changeTool { $0.status = .cancelled } }
        default: break
        }
    }

    /// Ends the open turn, and what was still open in it.
    private mutating func close(_ stop: ChatTurn.Stop) {
        guard openTurn != nil else { return }
        let last = turns.count - 1
        for item in turns[last].items { if case .approval(let approval) = item.content, let tool = approval.tool { left(tool) } }
        for index in turns[last].items.indices {
            weigh(last, index) { Self.close(&$0) }
        }
        for item in turns[last].items { if case .approval(let approval) = item.content, let tool = approval.tool { refused(tool) } }
        turns[last].stop = stop
        crew = nil
        retrying = false
        stopping = false
    }
    private static func close(_ content: inout ChatItem.Content) {
        switch content {
        case .assistant, .thinking:
            content.changeText { $0.streaming = false }
            content.changeThinking { $0.streaming = false }
        case .tool:
            content.changeTool { call in
                if call.inputState == .streaming { call.inputState = .incomplete }
                if call.status == .pending || call.status == .running { call.status = .cancelled }
            }
        case .approval(var approval) where approval.pending:
            approval.resolution = .cancelled
            content = .approval(approval)
        case .question(var question) where question.pending:
            question.resolution = .cancelled
            content = .question(question)
        case .compaction(var compaction) where !compaction.done:
            compaction.done = true
            content = .compaction(compaction)
        default: break
        }
    }

    /// The status follows from what is open: a question or an approval nobody has answered yet, a request that is
    /// tried again, or a turn at work.
    private mutating func settle() {
        guard !session.ended else { return }
        guard openTurn != nil else {
            retrying = false
            if session.status != .starting { session.status = .idle }
            return
        }
        session.status = pendingApproval != nil ? .waitingApproval
            : pendingQuestion != nil ? .waitingQuestion
            : retrying ? .retrying : .working
    }

    /// Forgets the item `id` and everything after it, as a harness does that went back to before the person's message:
    /// later turns go, and a turn left with nothing goes too. Nil forgets every turn. An id the transcript does not have
    /// forgets nothing.
    mutating func forget(from id: String?) {
        guard let id else {
            turns = []
            places = [:]
            weight = ContextWeight()
            settle()
            return
        }
        guard let place = places[id] else { return }
        turns.removeSubrange((place.turn + 1)...)
        turns[place.turn].items.removeSubrange(place.item...)
        if turns[place.turn].items.isEmpty { turns.removeLast() }
        places = [:]
        for (turn, made) in turns.enumerated() {
            for (item, entry) in made.items.enumerated() { places[entry.id] = Place(turn: turn, item: item) }
        }
        retrying = false
        weight = .of(turns, harness: session.harness)
        settle()
    }

    /// Puts `next` in the place of the turns, as they were said again with what the column showed before (see
    /// `ChatSessionController.carried`). Nothing else changes.
    mutating func carry(_ next: [ChatTurn]) {
        turns = next
        places = [:]
        for (turn, made) in turns.enumerated() {
            for (item, entry) in made.items.enumerated() { places[entry.id] = Place(turn: turn, item: item) }
        }
        weight = .of(turns, harness: session.harness)
        settle()
    }

    private func unique(turn id: String) -> String {
        guard turns.contains(where: { $0.id == id }) else { return id }
        var number = 2
        while turns.contains(where: { $0.id == "\(id)-\(number)" }) { number += 1 }
        return "\(id)-\(number)"
    }
    private mutating func unique(note prefix: String) -> String {
        repeat { notes += 1 } while places["\(prefix)-\(notes)"] != nil
        return "\(prefix)-\(notes)"
    }
}

extension ChatItem.Content {
    // Each takes the value out of the case before it changes it, so that a long text is not copied for every piece
    // that is added to it. They return whether the content was of that kind.
    @discardableResult mutating func changeText(_ change: (inout ChatText) -> Void) -> Bool {
        guard case .assistant(var value) = self else { return false }
        self = .plan([])
        change(&value)
        self = .assistant(value)
        return true
    }
    @discardableResult mutating func changeThinking(_ change: (inout ChatThinking) -> Void) -> Bool {
        guard case .thinking(var value) = self else { return false }
        self = .plan([])
        change(&value)
        self = .thinking(value)
        return true
    }
    @discardableResult mutating func changeTool(_ change: (inout ChatToolCall) -> Void) -> Bool {
        guard case .tool(var value) = self else { return false }
        self = .plan([])
        change(&value)
        self = .tool(value)
        return true
    }
}

extension ChatToolCall {
    mutating func change(_ update: ChatToolUpdate) {
        if let name = update.name { self.name = name }
        if let title = update.title { self.title = title }
        if let kind = update.kind { self.kind = kind }
        if let status = update.status {
            self.status = status
            if status == .running { unanswered = false }
        }
        if let diffs = update.diffs { self.diffs = diffs }
        if let locations = update.locations { self.locations = locations }
        if let denied = update.denied { self.denied = denied }
        if let stopped = update.stopped { self.stopped = stopped }
        if let unanswered = update.unanswered { self.unanswered = unanswered }
    }
}
