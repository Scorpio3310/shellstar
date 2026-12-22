import SwiftUI
import AppKit

// A turn that went wrong, or a program that went, as a card with a way on: Try Again, Continue, Compact, Restart or Open
// in Terminal, as each case has one, and Copy Error always. A harness that is not signed in says so, with its terminal
// to sign in there and Try Again after it. A message the harness never answered because its program went goes back
// into the composer.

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
        case .error(let words)?: words.map { signsIn($0) ? .signIn($0) : tooLarge($0) ? .tooLarge($0) : .failed($0) } ?? .failed(nil)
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
        case .stopped: "\(name) stopped. The next message starts it again."
        case .setup(let problem): problem.title
        case .signIn: "\(name) needs you to sign in"
        case .unread: ChatUnfollowed.title(name, version: nil)
        }
    }

    /// A program's end that the app said in a line of its own words, "Codex stopped (exit code 1).": the title says it,
    /// without the period, and the card shows no well that says it again.
    func said(_ name: String) -> String? {
        guard case .exited(let words) = self else { return nil }
        let line = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix(name + " "), !line.contains("\n"), line.count <= 80 else { return nil }
        return line.hasSuffix(".") ? String(line.dropLast()) : line
    }

    /// The turn of the program's end, which is no turn.
    static let program = "program"

    /// The program's words, for the card and Copy Error.
    var words: String? {
        switch self {
        case .failed(let words): words
        case .tooLarge(let words), .exited(let words), .signIn(let words): words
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
        case .failed, .exited, .tooLarge, .unread: "xmark.octagon.fill"
        case .setup: "exclamationmark.triangle.fill"
        case .signIn: "person.crop.circle.badge.exclamationmark"
        }
    }
    /// Whether its words are the app's own, said under the title as a sentence, and not a program's output in a well.
    var prose: Bool { if case .setup = self { true } else { false } }

    /// A problem to put right, in red, or a stop to know of.
    var serious: Bool {
        switch self {
        case .failed, .tooLarge, .exited, .setup, .unread: true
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
    static func ending(_ placed: [Placed], phase: ChatSessionController.Phase, setup: ChatSetupProblem? = nil,
                       unfollowed: ChatUnfollowed? = nil) -> [Placed] {
        if let unfollowed { return placed + [Placed(block: .problem(turn: ChatProblem.program, .unread(unfollowed)), turn: ChatProblem.program)] }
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
            if case .user(let message) = item.content { return message }
        }
        return nil
    }

    /// Whether the conversation ends in the card of a failure: of its newest turn, or of its program. No notice stands over
    /// the composer then.
    var endsInFailure: Bool {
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

    /// Whether the card has a way on.
    private var acts: Bool {
        let newest = turn == Self.program || conversation.newest(turn)
        switch problem {
        case .failed: return newest && conversation.prompt(of: turn) != nil
        case .cut, .tooLarge, .signIn: return newest
        case .refused, .stopped, .setup: return false
        case .exited, .unread: return true
        }
    }

    /// The harness's version is the app's to know, not the problem's.
    private var title: String {
        if case .unread = problem { return ChatUnfollowed.title(chat.harness.name, version: state.installedVersions[chat.tool]) }
        return problem.title(chat.harness.name)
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
            if let words = problem.words?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty, problem.said(chat.harness.name) == nil,
               !problem.prose {
                Text(words)
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(ChatInk.secondary)
                    .lineLimit(6).textSelection(.enabled)
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
            }
            HStack(spacing: 8) {
                if let words = problem.words, !words.isEmpty {
                    Button("Copy Error") { ChatCopy.put(words) }
                }
                if case .unread(let found) = problem {
                    Button("Copy Details") { ChatCopy.put(state.details(of: found.unread, loss: found.loss, harness: chat.harness)) }
                        .help("The versions and the names of what was not understood, and nothing of the conversation")
                }
                Spacer(minLength: 8)
                actions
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

    /// What can be done, in a sentence.
    private var advice: String? {
        let name = chat.harness.name, newest = turn == Self.program || conversation.newest(turn)
        switch problem {
        case .failed: return newest ? "Try again, or choose another model in the composer." : nil
        case .cut: return newest ? "Continue asks the model to go on where it stopped." : nil
        case .tooLarge:
            guard newest else { return nil }
            return conversation.compacts ? "Compact the conversation to make room for more, or go on in \(name)’s terminal."
                : "Go on in \(name)’s terminal, which can compact the conversation, or begin a new chat."
        case .refused, .stopped: return nil
        case .signIn: return newest ? ChatProblem.signInAdvice(chat.harness.id) : nil
        case .exited: return "Restart it to go on here, or open the conversation in \(name)’s terminal."
        // The app's own words, as prose rather than a program's output, and how to put it right.
        case .setup(let setup): return setup.words + " " + setup.advice
        case .unread: return ChatUnfollowed.words(name, begun: conversation.turns.contains { $0.stop != nil && $0.stop != .cancelled || $0.items.count > 1 })
        }
    }

    @ViewBuilder private var actions: some View {
        let newest = turn == Self.program || conversation.newest(turn)
        switch problem {
        case .failed:
            if newest, let message = conversation.prompt(of: turn) {
                Button("Try Again") { act { try await conversation.send(message.text, attachments: message.attachments) } }
                    .buttonStyle(.borderedProminent)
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
                let terminal = Button("Open in Terminal") { Task { await state.move(chat, to: .terminal) } }
                let again = Button("Try Again") { act { try await conversation.signedIn(retrying: turn) } }
                if ChatProblem.visited(chat.leftChatView, session: conversation.session, turns: conversation.turns.count) {
                    terminal
                    again.buttonStyle(.borderedProminent)
                } else {
                    again
                    terminal.buttonStyle(.borderedProminent)
                }
            }
        case .refused, .stopped, .setup:
            EmptyView()
        case .exited:
            Button("Open in Terminal") { Task { await state.move(chat, to: .terminal) } }
            Button("Restart") { conversation.begin() }
                .buttonStyle(.borderedProminent)
        case .unread:
            Button(SoftwareUpdate.menuTitle) { NSApp.sendAction(#selector(AppDelegate.checkForUpdates(_:)), to: nil, from: nil) }
                .help("Asks GitHub for a newer \(appName)")
            Button("Open in Terminal") { Task { await state.goOnInTerminal(chat) } }
                .buttonStyle(.borderedProminent)
        }
    }

    private func act(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            do { try await work() } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            busy = false
        }
    }
}
