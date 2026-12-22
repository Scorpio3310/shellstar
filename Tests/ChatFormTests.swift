import AppKit
import SwiftUI

extension Tests {
    /// What the person chose and wrote on a card that waits stays with the conversation: over a look at another chat, which
    /// takes the card's view away, and, the words, over a quit. Part of SHELLSTAR_TEST_ONLY=chatcommands.
    static func chatForms(_ root: URL) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }), folder = "/Users/person/coffee-store"
        let state = PickerState(store: Store(root.appendingPathComponent("chat-forms")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let chat = OpenChat.still(folder: folder, model: "m", tool: "claude", mode: .resume, phase: .running, activity: .idle), fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: "m", session: nil) { _ in fake }
        chat.enterChat(conversation, resting: true)
        let question = ChatQuestion(parts: [.init(text: "Which colour?", choices: [.init(label: "Violet"), .init(label: "Coral")]),
                                            .init(text: "Which pages?", choices: [.init(label: "Cart"), .init(label: "Receipt")], multiple: true)])
        try await conversation.send("Paint the button")
        _ = await commandSoon { conversation.status == .working }
        await fake.say(.question(id: "q", question))
        _ = await commandSoon { conversation.pendingQuestion != nil }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        /// The chat comes on show, as it does when the person chooses it in the sidebar.
        func show() { window.contentView = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: conversation)) }
        func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        func others() -> [NSTextField] {
            window.contentView?.layoutSubtreeIfNeeded()
            return fields(window.contentView!).filter { ($0.placeholderString ?? $0.placeholderAttributedString?.string) == "Other…" }
        }
        show()
        let both = await commandSoon { others().count == 2 }
        guard both else { return check(false, "The card has a field for each question: \(others().count)") }
        check(window.makeFirstResponder(others()[0]), "The field takes the keyboard")
        (window.firstResponder as? NSTextView)?.insertText("teal, like the logo", replacementRange: NSRange(location: NSNotFound, length: 0))
        let written = await commandSoon { conversation.answerWords == ["teal, like the logo"] }
        window.contentView = NSView()
        try await Task.sleep(for: .milliseconds(100))
        show()
        _ = await commandSoon { others().count == 2 && !others()[0].stringValue.isEmpty }
        check(written && others().map(\.stringValue) == ["teal, like the logo", ""],
              "What is written on a question's card is there again after a look at another chat: \(others().map(\.stringValue))")

        // The choices are kept in the same place, and what is not chosen is not said.
        var form = conversation.form(of: "q", question)
        form.choose(1, "Receipt")
        form.other[1] = "the page of thanks"
        conversation.forms["q"] = form
        check(conversation.form(of: "q", question).answers == [["teal, like the logo"], ["Receipt"]] && conversation.answerWords == ["teal, like the logo"],
              "So are the choices: \(conversation.form(of: "q", question).answers)")
        var other = question
        other.parts.removeLast()
        check(conversation.form(of: "q", other).answers == [[]], "Another question by the same id starts anew")

        // A quit ends the question. Its words go on in the composer, after what that holds.
        conversation.draft = "And the tests"
        let kept = KeptComposer(conversation), after = ChatSessionController(harness: "claude", folder: folder, model: "m") { _ in FakeChatEngine() }
        kept?.restore(into: after)
        check(after.draft == "And the tests\n\nteal, like the logo" && conversation.draft == "And the tests",
              "Over a quit the words are in the composer: \(after.draft.debugDescription)")
        conversation.draft = ""
        check(KeptComposer(conversation)?.draft.text == "teal, like the logo", "Also when it held nothing")

        try await conversation.answer("q", conversation.form(of: "q", question), question: question)
        check(conversation.forms.isEmpty && conversation.answerWords.isEmpty && KeptComposer(conversation) == nil, "Answered, the card holds nothing any more")

        // The mode picked on a plan's card, and what Start does with it.
        var plan = ChatApproval(tool: nil, kind: .other, summary: "Start on the plan", options: [.session, .once, .deny])
        plan.plan = "1. Paint the button"
        await fake.say(.approval(id: "plan", plan))
        _ = await commandSoon { conversation.pendingApproval != nil }
        // SwiftUI builds its tree of elements once something asks for it, as VoiceOver does.
        func asked(_ on: Bool) {
            _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface")
        }
        asked(true)
        defer { asked(false) }
        func elements(_ object: NSObject, depth: Int = 0) -> [(node: FormAccessibility, label: String, value: String)] {
            guard depth < 60 else { return [] }
            let node = unsafeBitCast(object, to: FormAccessibility.self)
            func says(_ selector: Selector) -> Bool { object.responds(to: selector) }
            let children = says(#selector(FormAccessibility.accessibilityChildren)) ? (node.accessibilityChildren?() ?? []).compactMap { $0 as? NSObject } : []
            let label = says(#selector(FormAccessibility.accessibilityLabel)) ? node.accessibilityLabel?() ?? "" : ""
            let value = says(#selector(FormAccessibility.accessibilityValue)) ? node.accessibilityValue?() as? String ?? "" : ""
            return [(node, label, value)] + children.flatMap { elements($0, depth: depth + 1) }
        }
        func start() -> FormAccessibility? {
            window.contentView?.layoutSubtreeIfNeeded()
            return elements(window).first { $0.label == "Start" || $0.value == "Start" }?.node
        }
        conversation.starts["plan"] = .once
        window.contentView = NSView()
        try await Task.sleep(for: .milliseconds(100))
        show()
        let offered = await commandSoon { start() != nil }, pressed = start()?.accessibilityPerformPress?() ?? false
        let started = await commandSoon { await fake.asked.last == "respond plan once" }
        check(started, "The mode picked on a plan's card is there after a look at another chat, and Start goes on in it: "
              + "\(await fake.asked.last ?? "nothing"), offered \(offered), pressed \(pressed), \(elements(window).map { $0.label + "|" + $0.value }.filter { $0 != "|" })")
        await conversation.stop()
    }
}

/// What the checks ask of an element of the accessibility tree that SwiftUI builds.
@objc private protocol FormAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityLabel() -> String?
    @objc optional func accessibilityValue() -> Any?
    @objc optional func accessibilityPerformPress() -> Bool
}
