import SwiftUI
import AppKit

// A turn that went wrong, or a program that went, as a card with a way on: Try Again, Continue, Compact, Restart or Open
// in Terminal, as each case has one, and Copy Error always. A harness that is not signed in says so, with its terminal
// to sign in there and Try Again after it. A message whose harness did not start stays in the conversation, over its card, and one
// that it never answered because its program went later goes back into the composer.

/// What went wrong.
enum ChatProblem: Equatable, Sendable {
    /// The turn failed, in the program's words when it gave any.
    case failed(String?)
    /// The reply reached the longest the model may write.
    case cut
    /// The conversation no longer fits the model's context.
    case tooLarge(String)
    /// The model would not answer.
    case refused
    /// The program went by itself, with what it said.
    case exited(String)
    /// It did not start for the message that stands over the card (ChatWay.swift).
    case unstarted(String)
    /// The program went with no error: it was stopped, or ended well. The next message starts it again.
    case stopped
    /// The chat's setup kept the program from starting (`ChatEngineError.setup`): no Restart helps until it is put right.
    case setup(ChatSetupProblem)
    /// The harness is not signed in to its own service, in its words (see `signsIn`): the turn, or the program's start,
    /// failed for that. Its terminal is where it signs in.
    case signIn(String)
    /// The Chat view can't follow the harness: it said too much that the app does not know (see ChatUnread.swift).
    case unread(ChatUnfollowed)

    /// The problem a turn's end says, if any.
    static func of(_ stop: ChatTurn.Stop?) -> ChatProblem? {
        switch stop {
        // The engine's memory guard may call a prompt too long as well, for this Mac and not for the model.
        case .error(let words)?:
            words.map { signsIn($0) ? .signIn($0) : tooLarge($0) && TurnError.cause(of: TurnError.describe($0) ?? "") != .memory ? .tooLarge($0) : .failed($0) }
                ?? .failed(nil)
        case .maxTokens?: .cut
        case .refusal?: .refused
        default: nil
        }
    }

    /// Whether the words say that the conversation is too long for the model: Claude Code's "Prompt is too long",
    /// Codex's context window, an OpenAI-style server's maximum context length, llama.cpp's and oMLX's context size.
    static func tooLarge(_ words: String) -> Bool {
        let said = words.lowercased()
        return ["prompt is too long", "context window", "context length", "context_length", "maximum context", "too many tokens",
                "exceeds the context", "exceed_context", "context size", "input is too long", "contextwindowexceeded"]
            .contains { said.contains($0) }
    }

    /// Whether the words say that the harness is not signed in: Claude Code's "Not logged in · Please run /login", the
    /// Agent Client Protocol's `auth_required` error ("Authentication required", as Copilot CLI and Qwen Code answer
    /// `session/new` for it), OpenAI's answer to a Codex that has no sign-in and no key ("Missing bearer or basic
    /// authentication in header"), Oh My Pi's "Use /login, set an API key environment variable…", and a sign-in that ran
    /// out ("Please log out and sign in again"). An ACP agent's `auth_required` in other words is said after the protocol's
    /// (`Acp.Failure.said`). A key that the model's server did not take is the chat's engine's, which no sign-in puts
    /// right: Claude Code's "Invalid API key · Please run /login" is not one.
    static func signsIn(_ words: String) -> Bool {
        let said = words.lowercased()
        return ["not logged in", "not signed in", "authentication required", "missing bearer or basic authentication",
                "use /login", "sign in again", "log in again", "login again"]
            .contains { said.contains($0) }
    }

    /// How to sign in: in the harness's terminal, with the command it takes there where it has one.
    static func signInAdvice(_ harness: String) -> String {
        let command = ["claude": "/login", "copilot": "/login", "qwen": "/auth"][harness]
        return command.map { "Open in Terminal and sign in there with \($0), then try again." }
            ?? "Open in Terminal to sign in there, then try again."
    }

    /// Whether the chat was in its terminal since its sign-in card came: what is left to do then is to try again.
    /// `left` is what the conversation had as it moved there last, and `turns` how many it has now: one more, and the
    /// card is newer than that.
    static func visited(_ left: ChatLeft?, session: String?, turns: Int) -> Bool {
        left.map { $0.session == session && $0.turns.count >= turns } ?? false
    }

    /// The card's title, with the harness by its name (`name`).
    func title(_ name: String) -> String {
        switch self {
        case .failed: "\(name) ran into an error"
        case .cut: "The reply hit the model’s length limit"
        case .tooLarge: "The conversation no longer fits the model’s context"
        case .refused: "The model would not answer"
        case .exited: said(name) ?? "\(name) stopped"
        case .unstarted: silent(name) ? "\(name) didn’t answer" : "\(name) didn’t start"
        case .stopped: "\(name) stopped. The next message starts it again."
        case .setup(let problem): problem.title
        case .signIn: "\(name) needs you to sign in"
        case .unread: ChatUnfollowed.title(name, version: nil)
        }
    }

    /// What stopped the turn, in the app's own words with the chat's engine by its name. Nil where it has none.
    func reason(engine: String?) -> String? {
        let own: String? = switch self { case .failed(let words): words; case .unstarted(let words): words; default: nil }
        guard let words = own, let said = TurnError.describe(words) else { return nil }
        let named = TurnError.named(said, engine: engine ?? "The engine")
        return TurnError.cause(of: said) != .server || named != said ? named : nil
    }
    /// The card's title: what stopped the turn, where the app has words for it, else as `title(_:)`.
    func title(_ name: String, engine: String?) -> String { reason(engine: engine) ?? title(name) }

    /// A program's end that the app said in a line of its own words, "Codex stopped (exit code 1).": the title says it,
    /// without the period, and the card shows no well that says it again.
    func said(_ name: String) -> String? {
        guard case .exited(let words) = self else { return nil }
        let line = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix(name + " "), !line.contains("\n"), line.count <= 80 else { return nil }
        return line.hasSuffix(".") ? String(line.dropLast()) : line
    }

    /// What is said of a harness that was started and has said nothing for as long as the app waits. It didn't answer in a way that the app
    /// doesn't know: it didn't answer.
    static func silence(_ name: String) -> String { "\(name) didn’t answer." }
    func silent(_ name: String) -> Bool { words?.hasSuffix(Self.silence(name)) == true }
    /// The program's words for the card's well: without the line that its title says already.
    func well(_ name: String) -> String? {
        guard said(name) == nil, !prose, var words = words?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if case .unstarted = self, silent(name) { words = String(words.dropLast(Self.silence(name).count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        return words.isEmpty ? nil : words
    }

    /// The turn of the program's end, which is no turn.
    static let program = "program"

    /// The program's words, for the card and Copy Error.
    var words: String? {
        switch self {
        case .failed(let words): words
        case .tooLarge(let words), .exited(let words), .unstarted(let words), .signIn(let words): words
        case .setup(let problem): problem.words
        case .cut, .refused, .stopped, .unread: nil
        }
    }

    /// The one mark of a failure, a red octagon, as every card that went wrong has it; a stop to know of has a quiet one.
    var symbol: String {
        switch self {
        case .cut: "text.append"
        case .refused: "hand.raised"
        case .stopped: "stop.circle"
        case .failed, .exited, .unstarted, .tooLarge, .unread: "xmark.octagon.fill"
        case .setup: "exclamationmark.triangle.fill"
        case .signIn: "person.crop.circle.badge.exclamationmark"
        }
    }
    /// Whether its words are the app's own, said under the title as a sentence, and not a program's output in a well.
    var prose: Bool { if case .setup = self { true } else { false } }

    /// A problem to put right, in red, or a stop to know of.
    var serious: Bool {
        switch self {
        case .failed, .tooLarge, .exited, .unstarted, .setup, .unread: true
        case .cut, .refused, .stopped, .signIn: false
        }
    }
}

extension ChatBlock {
    /// A turn's problem, after what the turn said. The note of the error that the turn ended with says nothing more
    /// than the card, which takes its place and its words.
    static func problem(of turn: ChatTurn, after blocks: inout [ChatBlock]) {
        guard var problem = ChatProblem.of(turn.stop) else { return }
        if case .error(let words)? = turn.stop,
           let index = blocks.lastIndex(where: { if case .notice(_, let note) = $0 { note.level == .error } else { false } }),
           case .notice(_, let note) = blocks[index] {
            let said = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let words, !said.contains(words), !words.contains(said) {
                // A note of something else.
            } else {
                blocks.remove(at: index)
                let longer = words.map { $0.count >= said.count ? $0 : said } ?? said
                problem = ChatProblem.of(.error(longer)) ?? problem
            }
        }
        blocks.append(.problem(turn: turn.id, problem))
    }

    /// The column's blocks with the program's end: a turn that the program's going ended says so, and a program that went
    /// with no turn open has a card of its own at the end. One that went with no error says so in a line, after a
    /// conversation that has something in it.
    /// A run that its setup kept from starting (`setup`) has the card of that instead, with no Restart.
    /// So has one whose harness the Chat view lost (`unfollowed`), also while its program runs.
    /// `stands`: why the harness did not start for the message at the column's end, also in a chat from last time, where nothing ran yet.
    static func ending(_ placed: [Placed], phase: ChatSessionController.Phase, setup: ChatSetupProblem? = nil,
                       unfollowed: ChatUnfollowed? = nil, stands: String? = nil) -> [Placed] {
        if let unfollowed { return placed + [Placed(block: .problem(turn: ChatProblem.program, .unread(unfollowed)), turn: ChatProblem.program)] }
        if let stands {
            let why: ChatProblem = if let setup, stands.hasSuffix(setup.words) { .setup(setup) } else if ChatProblem.signsIn(stands) { .signIn(stands) } else { .unstarted(stands) }
            return placed + [Placed(block: .problem(turn: ChatProblem.program, why), turn: ChatProblem.program)]
        }
        guard case .ended(let said) = phase else { return placed }
        if let setup, said == setup.words {
            return placed + [Placed(block: .problem(turn: ChatProblem.program, .setup(setup)), turn: ChatProblem.program)]
        }
        guard let error = said else {
            guard !placed.isEmpty else { return placed }
            return placed + [Placed(block: .problem(turn: ChatProblem.program, .stopped), turn: ChatProblem.program)]
        }
        // An ACP agent that answers `session/new` with `auth_required` goes before its first turn.
        let gone: ChatProblem = ChatProblem.signsIn(error) ? .signIn(error) : .exited(error)
        var all = placed
        if let last = all.last, case .problem(let turn, let problem) = last.block, problem.words == error {
            all[all.count - 1] = Placed(block: .problem(turn: turn, gone), turn: last.turn)
            return all
        }
        all.append(Placed(block: .problem(turn: ChatProblem.program, gone), turn: ChatProblem.program))
        return all
    }
}

extension ChatSessionController {
    /// The person's message of a turn, to send again.
    func prompt(of turn: String) -> ChatUserMessage? {
        guard let found = turns.first(where: { $0.id == turn }) else { return nil }
        for item in found.items where item.parent == nil {
            guard case .user(var message) = item.content else { continue }
            // Its notes are looked up anew: the lines may be elsewhere by now.
            let own = ChatLineNote.parted(message.text)
            (message.text, message.attachments) = (own.text, own.notes.map { ChatAttachment($0) } + message.attachments)
            return message
        }
        return nil
    }

    /// Whether the conversation ends in the card of a failure: of its newest turn, of its program, or of a harness that the
    /// Chat view lost. No notice stands over the composer then.
    var endsInFailure: Bool {
        if unfollowed != nil { return true }
        guard transcript.openTurn == nil else { return false }
        if case .ended(_?) = phase { return true }
        return ChatProblem.of(turns.last?.stop) != nil
    }
    /// Whether `turn` is the newest and nothing runs or waits: what its card sends goes on from it.
    func newest(_ turn: String) -> Bool { turns.last?.id == turn && transcript.openTurn == nil && queued.isEmpty }

    /// Try Again on a sign-in card, once the person has signed in: the harness starts again, as it reads its sign-in
    /// when it starts, and the turn's message goes again. A program that went has its message back in the composer
    /// (`giveBack`), to send once it runs.
    func signedIn(retrying turn: String) async throws {
        guard active else { return begin() }
        let message = prompt(of: turn)
        await restart()
        if let message { try await send(message.text, attachments: message.attachments) }
    }

    /// A message the harness had not answered when its program went goes back into the composer, with its files,
    /// unless the person has written something since.
    func giveBack() {
        guard let message = unanswered else { return }
        unanswered = nil
        guard draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, attachments.isEmpty else { return }
        draft = message.text
        attachments = message.attachments
    }

}

/// The card of a problem: what went wrong in a line, the program's words, and the ways on.
struct ChatProblemCard: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    /// The turn it is about, or `program` for the program's end.
    let turn: String
    let problem: ChatProblem
    @State private var busy = false

    /// The turn of a program's end, which is no turn.
    static let program = ChatProblem.program

    var body: some View {
        if case .setup(let setup) = problem, let stop = setup.fence {
            FenceNotice(state: state, chat: chat, problem: setup, stop: stop)
        } else if problem.words == nil, !acts {
            // Nothing to do or to copy: a line, as a note is.
            Label(problem.title(chat.harness.name), systemImage: problem.symbol)
                .font(.callout).foregroundStyle(ChatInk.secondary)
        } else {
            card
        }
    }

    /// The card is about the message that stands over it, which has not gone.
    private var stands: Bool { turn == Self.program && conversation.way?.failed != nil }
    /// Whether the card has a way on.
    private var acts: Bool {
        if stands { return true }
        let newest = turn == Self.program || conversation.newest(turn)
        switch problem {
        case .failed: return newest && conversation.prompt(of: turn) != nil
        case .cut, .tooLarge, .signIn: return newest
        case .refused, .stopped, .setup: return false
        case .exited, .unstarted, .unread: return true
        }
    }

    /// The card's buttons: what copies at the front, with its symbol alone where room is short, and the ways on at the end.
    private func ways(short: Bool) -> some View {
        HStack(spacing: 8) {
            copies(short: short)
            Spacer(minLength: 8)
            HStack(spacing: 8) { lighter; elsewhere; actions }.fixedSize()
        }
    }
    /// The same in two rows, for a turn that stopped for want of memory beside an open pane: what makes room over the rest. In three where
    /// the message can be changed too.
    private var stacked: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 8) {
                copies(short: true)
                Spacer(minLength: 8)
                HStack(spacing: 8) { lighter }.fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { elsewhere; actions }.fixedSize()
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) { elsewhere }.fixedSize()
                    HStack(spacing: 8) { actions }.fixedSize()
                }
            }
        }
    }
    @ViewBuilder private func copies(short: Bool) -> some View {
        if let words = problem.words, !words.isEmpty {
            copy("Copy Error", short: short, help: short ? "Copy Error" : "") { words }
        }
        if case .unread(let found) = problem {
            copy("Copy Details", short: short, help: "Copies the versions and the names of what was not understood, and nothing of the conversation") {
                state.details(of: found.unread, loss: found.loss, harness: chat.harness)
            }
        }
    }
    @ViewBuilder private func copy(_ title: String, short: Bool, help: String, _ words: @escaping () -> String) -> some View {
        let button = Button(title, systemImage: "doc.on.doc") { ChatCopy.put(words()) }.help(help)
        if short { button.labelStyle(.iconOnly) } else { button.labelStyle(.titleOnly).fixedSize() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: problem.symbol).font(.system(size: 14))
                    .foregroundStyle(problem.serious ? AnyShapeStyle(.red) : AnyShapeStyle(ChatInk.secondary))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.semibold)
                    if let advice { Text(advice).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            if let words = problem.well(chat.harness.name) {
                Text(words)
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(ChatInk.secondary)
                    .lineLimit(6).textSelection(.enabled)
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
            }
            // Beside an open pane there may be no room for every button: Copy Error then keeps its symbol alone.
            ViewThatFits(in: .horizontal) {
                ways(short: false)
                ways(short: true)
                if lacksMemory && (conversation.compacts || !others.isEmpty) || updates { stacked }
            }
            .disabled(busy)
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    /// What went wrong. Where the app knows what stopped the turn, its own words for that, the ones the chat's row and its
    /// notification have: "oMLX did not answer". The program's stand under it.
    /// The harness's version is the app's to know, not the problem's.
    private var title: String {
        if case .unread = problem { return ChatUnfollowed.title(chat.harness.name, version: state.installedVersions[chat.tool]) }
        return problem.title(chat.harness.name, engine: chat.engine?.name)
    }
    /// What stopped the turn: the engine's connection, its memory, or its server.
    private var cause: TurnError.Cause { TurnError.cause(of: problem.reason(engine: nil) ?? "") }
    /// How the chat's engine is now, by the status bar's own word.
    private var engine: ChatHeader.Facts { ChatHeader.Facts(state, of: chat) }
    /// Whether the app can start the engine that did not answer.
    private var starts: Bool { silent && engine.action == .start }
    /// The engine did not answer and, as far as the app knows, does not yet.
    private var silent: Bool { cause == .connection && engine.engine != .running }
    /// The harness can't be followed: a newer app may be able to.
    private var updates: Bool { if case .unread = problem { true } else { false } }
    /// The newest turn stopped for want of memory.
    private var lacksMemory: Bool {
        switch problem {
        case .failed, .unstarted: cause == .memory && (turn == Self.program || conversation.newest(turn))
        default: false
        }
    }
    /// Models whose memory can be freed for this chat's, after a turn that stopped for want of it.
    private var others: [String] {
        cause == .memory && state.catalog.state == .ready ? state.others(of: chat) : []
    }

    /// What can be done, in a sentence.
    private var advice: String? {
        let name = chat.harness.name, newest = turn == Self.program || conversation.newest(turn)
        // While nobody is there it waits for its engine.
        if case .failed = problem, let until = chat.away?.engineUntil, conversation.turns.last?.id == turn {
            return "It goes on by itself once \((chat.engine ?? state.engine).name) answers, until \(LaterClock().time(until))."
        }
        switch problem {
        case .unstarted where cause == .server:
            return (problem.silent(name) ? "It was started, but said nothing. " : "") + "Your message hasn’t been sent. Try again, or change it first."
        case .failed, .unstarted:
            guard newest else { return nil }
            switch cause {
            case .connection: return engine.engine == .running ? "It runs again now." : "Try again once it runs."
            // As the bar over a terminal says it, which has the same ways on.
            case .memory: return ChatStopBar.advice(.memory, compacting: conversation.compacts, freeing: !others.isEmpty)
            case .server: return "Try again, or choose another model in the field."
            }
        case .cut: return newest ? "Continue asks the model to go on where it stopped." : nil
        case .tooLarge:
            guard newest else { return nil }
            return conversation.compacts ? "Compact the conversation to make room for more, or go on in \(name)’s terminal."
                : "Go on in \(name)’s terminal, which can compact the conversation, or begin a new chat."
        case .refused, .stopped: return nil
        case .signIn: return newest ? ChatProblem.signInAdvice(chat.harness.id) : nil
        case .exited where state.endpointUnsaid(of: chat): return "Allow it, then restart \(name) here."
        case .exited: return "Restart it to go on here, or open the conversation in \(name)’s terminal."
        // The app's own words, as prose rather than a program's output, and how to put it right.
        case .setup(let setup): return setup.words + " " + setup.advice
        case .unread: return ChatUnfollowed.words(name, begun: conversation.turns.contains { $0.stop != nil && $0.stop != .cancelled || $0.items.count > 1 })
        }
    }

    /// What makes room for the model after a turn that stopped for want of memory: a shorter conversation, other models' memory.
    @ViewBuilder private var lighter: some View {
        if updates {
            Button(SoftwareUpdate.menuTitle) { NSApp.sendAction(#selector(AppDelegate.checkForUpdates(_:)), to: nil, from: nil) }
                .help("Asks GitHub for a newer \(appName)")
        }
        if lacksMemory, conversation.compacts {
            Button("Compact") { act { try await conversation.compact() } }
                .help("Has \(chat.harness.name) summarize the conversation so far, so that the prompt gets shorter")
        }
        if lacksMemory, !others.isEmpty {
            Button("Unload Other Models…") { state.requestUnloadOthers(chat) }
                .help("Unloads \(Phrase.list(others)) to free memory. This chat's model stays loaded.")
        }
    }

    /// The conversation goes on with a model that needs less.
    @ViewBuilder private var elsewhere: some View {
        if lacksMemory, state.resumesElsewhere(chat) {
            Button("Resume with Another Model…") { state.resumeElsewhere(chat) }
                .help("Choose a model, then go on with this conversation, here. \(chat.harness.name) stops and starts again.")
        }
    }
    @ViewBuilder private var actions: some View {
        let newest = turn == Self.program || conversation.newest(turn)
        // A turn that nothing came of has its message sent again where it stands, as one does whose harness did not start.
        let again = { if stands { conversation.tryAgain() } else { act { try await conversation.again(turn) } } }
        let change = { if stands { conversation.changeFailed() } else { conversation.change(turn) } }
        switch problem {
        case .unstarted where state.endpointUnsaid(of: chat):
            Button("Edit", action: change)
            Button("Allow…") { state.askEndpoint() }.buttonStyle(.borderedProminent)
        case .unstarted where cause == .server:
            Button("Open in Terminal") { Task { await state.goOnInTerminal(chat) } }
            ChatAgainButtons(change: change, again: again)
        case .failed, .unstarted:
            // One way on beside Try Again: freeing memory where that is what lacks, else what looks into the engine. While
            // the engine is stopped, starting it is what helps, and Try Again waits for it.
            if newest, others.isEmpty, !starts, !state.starting(for: chat), ChatStopBar.offersCheck(cause) {
                CheckSetupButton(state: state, chat: chat)
            }
            if stands || newest && conversation.canGoAgain(turn) {
                ChatAgainButtons(leads: !silent, change: change, again: again)
            } else if newest, conversation.prompt(of: turn) != nil {
                let button = Button("Try Again", action: again)
                if silent { button } else { button.buttonStyle(.borderedProminent) }
            }
            if newest, starts {
                Button("Start \(engine.name)") { state.startServer(of: chat) }.buttonStyle(.borderedProminent)
            }
        case .cut:
            if newest {
                Button("Continue") { act { try await conversation.send("Continue from where you stopped.") } }
                    .buttonStyle(.borderedProminent)
            }
        case .tooLarge:
            if newest {
                Button("Open in Terminal") { Task { await state.move(chat, to: .terminal) } }
                if conversation.compacts {
                    Button("Compact") { act { try await conversation.compact() } }
                        .buttonStyle(.borderedProminent)
                }
            }
        case .signIn:
            if newest {
                // The step that comes next stands out: the terminal, to sign in there, then Try Again.
                let terminal = Button("Open in Terminal") { Task { if stands { await state.goOnInTerminal(chat) } else { await state.move(chat, to: .terminal) } } }
                let again = Button("Try Again") { if stands { conversation.tryAgain() } else { act { try await conversation.again(turn, afresh: true) } } }
                if stands || conversation.canGoAgain(turn) { Button("Edit", action: change) }
                if ChatProblem.visited(chat.leftChatView, session: conversation.session, turns: conversation.turns.count) {
                    terminal
                    again.buttonStyle(.borderedProminent)
                } else {
                    again
                    terminal.buttonStyle(.borderedProminent)
                }
            }
        case .setup where stands: ChatAgainButtons(change: change, again: again)
        case .refused, .stopped, .setup:
            EmptyView()
        case .exited:
            Button("Open in Terminal") { Task { await state.move(chat, to: .terminal) } }
            if state.endpointUnsaid(of: chat) {
                Button("Allow…") { state.askEndpoint() }.buttonStyle(.borderedProminent)
            } else {
                Button("Restart") { conversation.startAgain() }.buttonStyle(.borderedProminent)
            }
        case .unread:
            let terminal = Button("Open in Terminal") { Task { await state.goOnInTerminal(chat) } }
            if stands {
                terminal
                ChatAgainButtons(change: change, again: again)
            } else { terminal.buttonStyle(.borderedProminent) }
        }
    }

    private func act(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            await conversation.asked(work)
            busy = false
        }
    }
}
