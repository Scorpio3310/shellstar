import AppKit

// Asking before a click takes over: while the agent has a chat's browser, the person's click or key in the page does
// not reach the page. The agent pauses, and the question over the page (`BrowserTakeOverQuestion`) asks whether to
// take over. The agent's commands that change something wait for the answer; reading goes on. A command that was
// under way stops before its next click, key, character or navigation, and waits there: nothing reaches the page
// between the person's click and their answer. Take Over cancels it, as taking over always has; Let It Continue lets
// it go on where it was. A wait ends after `patience`, as a site question does, with a reply that says why.

/// A press of the person's in a page, as far as the question cares: whether it may reach the page, and whether it
/// answers the question.
enum BrowserPress: Equatable, Sendable {
    /// A mouse button: the left one, or the right one. A ⌘-click and a middle-click, which may open a tab, are asked
    /// about only when no tab came of them.
    case button
    /// A key, by its virtual key code, and whether it is the repeat of a key held down.
    case key(UInt16, repeated: Bool)

    /// Return and the keypad's Enter take over; Escape lets the agent continue.
    static let takeOverKeys: Set<UInt16> = [36, 76]
    static let continueKey: UInt16 = 53

    /// What a key answers to the question about a site: true for Allow (Return, the keypad's Enter), false for Don't
    /// Allow (Escape), nil for any other key.
    static func allows(_ code: UInt16) -> Bool? {
        takeOverKeys.contains(code) ? true : code == continueKey ? false : nil
    }

    /// Nil for what is not asked about. A key with ⌘ is the menus' before it is the page's, and Quit or Close Tab must
    /// not wait for a question: it goes on as it always did, and takes the browser over at once.
    init?(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown: self = .button
        case .keyDown where !event.modifierFlags.contains(.command): self = .key(event.keyCode, repeated: event.isARepeat)
        default: return nil
        }
    }
}

extension BrowserHub {
    /// The person pressed a button or a key in one of the chat's pages. True keeps it from the page.
    ///
    /// While a question shows, every press is kept from the page, and Return or Escape answers it. While the agent has
    /// the browser and Ask Before Taking Over is on, the press pauses the agent and asks. Otherwise the press goes on to
    /// the page and takes the browser over at once, as it always did.
    func holds(_ record: Record, _ press: BrowserPress) -> Bool {
        let chat = record.chat
        // A question about a site shows over the page, over the other question too: the page gets nothing until it is
        // answered, and Return or Escape answers it. A held key's repeats answer nothing.
        if policy.enabled, shown.contains(chat), approvals[chat] != nil {
            if case .key(let code, repeated: false) = press, let allowing = BrowserPress.allows(code) { answerSite(chat, allowing: allowing) }
            return true
        }
        if paused.contains(chat) {
            // A held key's repeats answer nothing: Return held down to pause must not take over as well.
            if case .key(let code, repeated: false) = press {
                if BrowserPress.takeOverKeys.contains(code) { answer(chat, takingOver: true) }
                if code == BrowserPress.continueKey { answer(chat, takingOver: false) }
            }
            return true
        }
        // The page shows a dialog of its own, which is the person's to answer: Return is OK, Escape is Cancel. The page
        // would get every other press only once it is answered, so they stop here, and take nothing over.
        if policy.enabled, let dialog = dialogs[chat]?.first(where: { $0.tab == record.name }) {
            if case .key(let code, repeated: false) = press { pressDialog(chat, dialog, code) }
            return true
        }
        // The question shows over the pane: without the pane, or with the browser off, there is none to ask.
        // Only while the agent is at work: a page it opened long ago, or none at all, is the person's to use at once.
        guard policy.enabled, policy.askBeforeTakeOver, owner(of: chat) == .agent, shown.contains(chat), atWork(chat) else { return false }
        paused.insert(chat)
        askedFrom[chat] = ObjectIdentifier(record)
        // The agent's pointer goes while the person decides: it would sit over the dimmed page.
        for each in records(chat) { each.page.hide() }
        return true
    }

    /// The person's answer, from the question's buttons or from Return and Escape. The held click is not sent again.
    func answer(_ chat: UUID, takingOver: Bool) {
        guard paused.contains(chat) else { return }
        if takingOver { takeOver(chat) } else { answered(chat) }
    }

    /// The question was answered, either way, by the question itself or by Take Over in the address: the agent is no longer
    /// paused. Don't Ask Again, if it was ticked, turns Ask Before Taking Over off.
    func answered(_ chat: UUID) {
        guard paused.contains(chat) else { return }
        let quiet = stopsAsking.contains(chat)
        unpause(chat)
        if quiet, policy.askBeforeTakeOver {
            var changed = policy
            changed.askBeforeTakeOver = false
            update(changed)
        }
    }

    /// The question goes without an answer, as when its tab closes or the pane is hidden: the agent goes on, as with
    /// Let It Continue, and Don't Ask Again counts for nothing.
    func unpause(_ chat: UUID) {
        paused.remove(chat)
        stopsAsking.remove(chat)
        askedFrom[chat] = nil
    }

    /// A tab closed: a question that came from it goes with it.
    func unpause(closing record: Record) {
        if askedFrom[record.chat] == ObjectIdentifier(record) { unpause(record.chat) }
    }

    /// How a wait for the person's answer ended.
    enum Answer: Equatable {
        /// Let It Continue, or the question went: the agent goes on.
        case goOn
        case takenOver
        /// Nobody answered within `patience`.
        case late
        /// The command itself was stopped, such as by its helper going away.
        case stopped
    }

    /// Waits while the chat's agent is paused: until the person answers, the question goes, or `patience` has passed,
    /// as a site question waits.
    func awaitAnswer(_ chat: UUID) async -> Answer {
        let clock = ContinuousClock(), deadline = clock.now + patience
        while paused.contains(chat) {
            if Task.isCancelled { return owner(of: chat) == .user ? .takenOver : .stopped }
            if clock.now >= deadline { return .late }
            try? await Task.sleep(for: .milliseconds(30))
        }
        if owner(of: chat) == .user { return .takenOver }
        return Task.isCancelled ? .stopped : .goOn
    }

    /// One of the agent's commands that change something, while it runs. Its page steps ask it before each one goes
    /// to the page; the person's own steps, a program's page and reading never have one.
    @MainActor final class Turn {
        weak var hub: BrowserHub?
        let chat: UUID
        let say: Speech
        /// Set when the person did not answer in time. The rest of the command does nothing, and its reply says why.
        var stop: Stop?
        /// A step of the command has gone to the page.
        var stepped = false
        init(hub: BrowserHub, chat: UUID, say: Speech) {
            self.hub = hub
            self.chat = chat
            self.say = say
        }

        /// The command this task runs for, if it is the agent's and changes something.
        @TaskLocal static var current: Turn?

        /// Before a step of the agent's command reaches the page: true when it may. While the person is asked whether
        /// to take over, the step waits for their answer. After Take Over, or once the command was stopped, it may not.
        static func pass() async -> Bool {
            guard let turn = current else { return true }
            if turn.stop != nil || Task.isCancelled { return false }
            guard let hub = turn.hub, hub.paused.contains(turn.chat) else {
                turn.stepped = true
                return true
            }
            switch await hub.awaitAnswer(turn.chat) {
            case .goOn:
                turn.stepped = true
                return true
            case .late:
                turn.stop = Stop(.timeout, turn.say.unanswered(hub.patience, partway: turn.stepped))
                return false
            case .takenOver, .stopped: return false
            }
        }
        /// Whether the command may show what it does now, without waiting: not once it was stopped or the person took
        /// over, nor while the person is asked. True outside the agent's changing commands.
        static var free: Bool {
            guard let turn = current else { return true }
            return turn.stop == nil && !Task.isCancelled && turn.hub?.paused.contains(turn.chat) != true
        }
        /// The same for a step that can fail: one that may not go on throws why.
        static func gate() async throws {
            guard await pass() else { throw current?.stop ?? CancellationError() }
        }
    }
}
