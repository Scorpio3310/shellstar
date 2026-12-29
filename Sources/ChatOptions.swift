import Foundation

// What a harness offers a chat in the Chat view beyond its messages: its own modes, its models, the harness's own ways
// of answering an approval, and what it can do at all (`ChatCapabilities`), so that the view shows the same controls for
// every harness and hides the ones a harness lacks. Claude Code and Codex have the app's own words for all of it, and
// the defaults here keep them as they were; an ACP agent (see `AcpEngine`) says its own as a session begins.

/// A mode the harness offers in its own words, as an ACP agent lists them: how far it goes without asking, or whether
/// it plans first. Its id is the harness's, and a chat in it has that id as its `ChatPermission`.
struct ChatModeOption: Equatable, Sendable, Identifiable {
    /// The harness's id for it: Qwen Code's "auto-edit", Copilot CLI's "…/session-modes#plan".
    var id: String
    /// As the harness names it: "Auto Edit".
    var name: String
    /// What it does, in the harness's words or the app's where the harness says something else (see `AcpHarness`).
    var description: String?
    /// The app's own mode it comes nearest to, for the menu's symbol and for the harness's terminal, which may know it
    /// by another word. Nil when it is like none of them.
    var nearest: ChatPermission?

    /// The chat's permission in this mode.
    var permission: ChatPermission { ChatPermission(rawValue: id) }
    /// The menu's symbol, as the app's own modes have them.
    var symbol: String { Self.symbol(nearest) }

    static func symbol(_ permission: ChatPermission?) -> String {
        switch permission {
        case ChatPermission.plan?: "list.bullet.clipboard"
        case ChatPermission.ask?: "hand.raised"
        case ChatPermission.acceptEdits?: "pencil"
        case ChatPermission.auto?: "checkmark.shield"
        case ChatPermission.bypass?: "exclamationmark.shield"
        default: "shield"
        }
    }
}

/// A model the harness offers, by its own id for it. A chat stays on its engine: one that would run elsewhere, as
/// OpenCode's free cloud models, Copilot CLI's Auto or a Goose provider of its own, has no `engineModel`, and the
/// engines leave it out of `ChatEngine.models`.
struct ChatModelOption: Equatable, Sendable, Identifiable {
    /// The harness's id for it: "shellstar/qwen3-coder", Hermes Agent's "custom:qwen3-coder".
    var id: String
    var name: String
    var description: String?
    /// The model on the chat's engine that it runs on, by the engine's id for it (the catalog's). Nil for one that
    /// runs anywhere else.
    var engineModel: String?

    var local: Bool { engineModel != nil }
}

/// One way of answering an approval that the harness offers itself, with its own words for it: ACP agents send a list
/// of them, each with an id, a label and a kind. Some labels say more than the kind can, as Qwen Code's "Switch to
/// Default Mode and allow once" or Mistral Vibe's "(this exact command)". Claude Code and Codex send none: their
/// approvals have the app's options alone (`ChatApproval.options`), in the app's words.
struct ChatApprovalChoice: Equatable, Sendable, Identifiable {
    /// ACP's kinds of answer.
    enum Kind: String, Equatable, Sendable {
        case allowOnce = "allow_once"
        case allowAlways = "allow_always"
        case rejectOnce = "reject_once"
        case rejectAlways = "reject_always"

        var allows: Bool { self == .allowOnce || self == .allowAlways }
    }
    /// The harness's id for it, by which it is answered.
    var id: String
    /// The harness's words for it. Nil where it has none of its own, as Goose, whose names are its ids: the app's words
    /// for `option` stand for it then.
    var label: String?
    var kind: Kind
    /// The app's own option it stands for, for the card's style, its keys and the words of the answer.
    var option: ChatApproval.Option

    /// The harness's choices as the app's options, in the order offered: allowing once is Allow Once, the first that
    /// allows from now on is for this chat, a second one (Vibe's "Always allow") or one for every project always, and every
    /// refusal is Deny.
    static func options(_ choices: [ChatApprovalChoice]) -> [ChatApproval.Option] {
        var seen: [ChatApproval.Option] = []
        for choice in choices where !seen.contains(choice.option) { seen.append(choice.option) }
        return seen
    }

    /// The app's option for each of the harness's kinds, in the order they come (see `options`). `everywhere` has the
    /// ones that are for every project by the harness's own words: one of those is never the narrower of two.
    static func options(for kinds: [Kind], everywhere: Set<Int> = []) -> [ChatApproval.Option] {
        var always = 0
        return kinds.enumerated().map { index, kind in
            switch kind {
            case .allowOnce: return .once
            case .allowAlways:
                if everywhere.contains(index) { return .always }
                always += 1
                return always == 1 ? .session : .always
            case .rejectOnce, .rejectAlways: return .deny
            }
        }
    }
}

extension ChatApproval {
    /// What the person can answer, as choices: the harness's own, or the app's options as choices whose ids are their
    /// names, with no label of their own, for the harnesses that have none.
    var offered: [ChatApprovalChoice] {
        if !choices.isEmpty { return choices }
        return options.map { option in
            ChatApprovalChoice(id: option.rawValue, label: nil, kind: option == .deny ? .rejectOnce : option == .once ? .allowOnce : .allowAlways,
                               option: option)
        }
    }
    /// The choice the person took, once they have.
    var taken: ChatApprovalChoice? {
        if let picked, let choice = choices.first(where: { $0.id == picked }) { return choice }
        guard case .chosen(let option)? = resolution else { return nil }
        return offered.first { $0.option == option }
    }
}

/// What a harness can do in the Chat view, so that the view hides what it lacks rather than offering it in vain.
struct ChatCapabilities: Equatable, Sendable {
    /// Takes pictures with a message.
    var images = true
    /// Files that the composer's @ finds in the project go with a message as the harness reads them.
    var fileSearch = true
    /// Has a plan mode, which reads and plans and changes nothing until the plan is accepted.
    var plan = true
    /// Keeps a to-do list as it works, which the view shows (`ChatEvent.plan`).
    var todo = true
    /// Can go back to an earlier message of the conversation: Edit on the person's messages. How far it goes back, and
    /// whether it puts the files back too, is the engine's `ChatEngine.rewinding`.
    var rewind = false
    /// Can branch a conversation off into a new one.
    var fork = false
    /// Asks questions with answers to choose from (`ChatEvent.question`). Without, the model asks in its reply.
    var questions = true
    /// Stops a turn and keeps the program for the next message.
    var interrupt = true
    /// Takes a reasoning effort, from those its engine lists (`ChatEngine.efforts`).
    var effort = true
    /// Says how full the model's context is, of a window it knows. Without, what the usage shows is the tokens alone.
    var exactContext = true
    /// Changes the model while it runs.
    var modelSwitch = true
    /// Has modes for how far it goes without asking.
    var modes = true
    /// Asks before it acts, in some mode at least. Hermes Agent asks only before edits and commands it thinks
    /// dangerous; Pi never asks.
    var approvals = true
    /// Says what an edit changed.
    var diffs = true
    /// Says what a whole turn changed, as Codex's turn diff does.
    var turnDiff = false
    /// Says when it compacts the conversation.
    var compaction = true
    /// Lists its earlier conversations. Without, one opens by its id alone.
    var sessionList = true
    /// Going on with a conversation, the harness says its past turns again, and they take the place of the ones the
    /// chat had (Codex's app-server, ACP's `session/load`).
    var replays = false
    /// Begins a conversation of its own in the Chat view, with no terminal first: a new chat can start there
    /// (Settings › Chats › Open New Chats In).
    var begins = true
    /// Compacts the conversation when asked, as Claude Code takes /compact for a message (`ChatEngine.compact`): Compact
    /// in the context's popover, and the strip over the composer as the context fills up. A harness whose engine offers
    /// a compact command of its own compacts with that, as Codex's and an ACP agent's may (see
    /// `ChatSessionController.compacts`).
    var compacts = true

    /// Takes a message while a turn runs, which the model reads after the step under way (`ChatEngine.add`).
    var adding = ChatTakes.kept
    /// Stops the step under way for such a message, and leaves the turn and what works beside it (`ChatEngine.add`).
    var stopsStep = false

    /// What the harness can do before its program has said, as the app knows each harness. An ACP agent says more of
    /// it as it starts (see `AcpEngine`).
    static func standard(_ harness: String) -> ChatCapabilities {
        var can = ChatCapabilities()
        // How each has a message while a turn runs, as it was tried (`AcpHarness.Adding`).
        can.adding = ["codex", "goose", "opencode", "hermes"].contains(harness) ? .given : .kept
        can.stopsStep = AcpHarness.harnesses.contains(harness)
        switch harness {
        case "claude":
            can.rewind = true
            return can
        case "codex":
            can.rewind = true
            can.turnDiff = true
            can.replays = true
            // Codex compacts with its compact command (`thread/compact/start`), once its engine offers it.
            can.compacts = false
            return can
        case "pi":
            // Pi's RPC (see `PiRpcEngine`): no plan and no to-do list. Its modes and approvals are the app's extension's
            // (`PiChat`), its questions other extensions' dialogs; it says its past turns again, and compacts when asked.
            can.plan = false; can.todo = false
            can.replays = true
            can.compacts = true
            return can
        default:
            break
        }
        // The ACP agents (see `AcpHarness`): `session/load` says the conversation again, and none of them says when it
        // compacts. Questions, plans and to-do lists are each harness's own.
        can.replays = true
        can.compaction = false
        can.compacts = false
        can.questions = false
        switch harness {
        case "copilot":
            can.todo = false; can.effort = false
        case "qwen":
            // Questions come as a permission request of its own (see `AcpEngine`); usage has no window.
            can.questions = true; can.todo = false; can.effort = false; can.exactContext = false
        case "vibe":
            can.plan = false
        case "omp":
            // Its edits' diffs, as Goose's, are read from the calls' input and output (see `AcpHarness.diffs`).
            break
        case "goose":
            can.plan = false; can.todo = false; can.sessionList = false
        case "opencode":
            break
        case "hermes":
            can.plan = false; can.sessionList = false
        case "openclaw":
            can.plan = false; can.todo = false; can.approvals = false; can.modelSwitch = false; can.diffs = false
            can.exactContext = false; can.modes = false; can.adding = .none
        default:
            can.plan = false; can.todo = false
        }
        return can
    }
}

extension ChatPermissionMode {
    /// The menu's item for a mode the harness offers in its own words.
    init(_ mode: ChatModeOption) {
        self.init(permission: mode.permission, title: mode.name, note: mode.description.map { MenuLines.fit($0) }, symbol: mode.symbol)
    }
}
