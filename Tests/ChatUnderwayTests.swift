import AppKit
import SwiftUI

// What was sent is in sight from Return on, at the end of the conversation, also while the program starts, until
// the harness's side says it. Between the two it used to show nowhere, and a new chat asked its first question again.

extension Tests {
    private static func underwaySoon(_ limit: Duration = .seconds(20), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    private static func people(_ turns: [ChatTurn]) -> [String] {
        turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
    }

    static func chatUnderway() async throws {
        for (harness, waits) in Harness.known.filter({ ChatSurface.begins($0.id) }).map({ ($0.id, $0.id == "codex") }) {
            let engine = FakeChatEngine(harness: harness, saysLate: true, waits: waits), words = "Which beans?"
            let talk = ChatSessionController(harness: harness, folder: "/tmp", model: "m") { _ in engine }
            talk.draft = words
            // Every moment from Return on: where the words are, and whether the chat looks as if nothing was ever said.
            var lost = 0, asks = 0, moments = 0
            func look() {
                moments += 1
                if !talk.queued.contains(where: { $0.text == words }), people(talk.said) != [words] { lost += 1 }
                if ChatDock.opens(talk, empty: talk.said.isEmpty) { asks += 1 }
            }
            let sending = Task { try await talk.submit() }
            _ = await underwaySoon { talk.draft.isEmpty }
            while await !engine.asked.contains("send " + words), moments < 100_000 { look(); await Task.yield() }
            for _ in 0 ..< 50 { look(); await Task.yield() }
            check(talk.turns.isEmpty && lost == 0 && asks == 0, "\(harness): from Return until it is said, the message is in sight at every moment, and the first question is not asked again: lost \(lost), asked \(asks) of \(moments)")
            await engine.says()
            while talk.turns.first?.items.isEmpty != false, moments < 200_000 { look(); await Task.yield() }
            look()
            try await sending.value
            check(lost == 0 && asks == 0 && people(talk.turns) == [words] && talk.said == talk.turns, "\(harness): then it stands there once: \(people(talk.said))")
            await talk.end()
        }

        // One that a harness that runs refuses is in the composer again, and nowhere else.
        let engine = FakeChatEngine(harness: "codex", saysLate: true, waits: true)
        let talk = ChatSessionController(harness: "codex", folder: "/tmp", model: "m") { _ in engine }
        talk.draft = "Which beans?"
        let sending = Task { try await talk.submit() }
        _ = await underwaySoon { await engine.asked.contains("send Which beans?") }
        check(talk.draft.isEmpty && people(talk.said) == ["Which beans?"], "On its way it is not in the composer")
        await engine.says(failing: .refused("No room."))
        let refused = await (try? sending.value) == nil
        check(refused && talk.draft == "Which beans?" && talk.said.isEmpty && talk.queued.isEmpty, "Refused, it is back in the composer, and only there: \(talk.draft) \(people(talk.said))")

        // The next message under a reply, and the program that goes before it has said it.
        talk.draft = ""
        try await underwayTurn(talk, engine, "Good morning")
        talk.draft = "And which water?"
        let next = Task { try await talk.submit() }
        _ = await underwaySoon { await engine.asked.contains("send And which water?") }
        check(people(talk.said) == ["Good morning", "And which water?"] && talk.said.count == talk.turns.count + 1 && ChatBlock.placed(talk.said).last?.above == 18, "A later one stands under the last reply, with the room of a message")

        // In the window: the column has it.
        let state = PickerState(store: Store(FileManager.default.temporaryDirectory.appendingPathComponent("underway-" + UUID().uuidString)), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let chat = OpenChat.still(folder: "/tmp", model: "m", tool: "codex", phase: .running)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: talk))
        enhancedAccessibility(true)
        var texts: [String] = []
        let seen = await underwaySoon {
            window.contentView?.layoutSubtreeIfNeeded()
            texts = elements(window).map(\.text)
            return texts.contains { $0.contains("And which water?") }
        }
        enhancedAccessibility(false)
        check(seen, "and the column shows it: \(texts.filter { !$0.isEmpty }.prefix(12))")
        window.contentView = nil
        window.close()
        await talk.end()
        await engine.says(failing: .notRunning)
        _ = try? await next.value
        check(people(talk.said) == ["Good morning"], "With the program gone it is on its way no longer: \(people(talk.said)), \(talk.draft)")
    }
    private static func underwayTurn(_ talk: ChatSessionController, _ engine: FakeChatEngine, _ words: String) async throws {
        talk.draft = words
        let sending = Task { try await talk.submit() }
        _ = await underwaySoon { await engine.asked.contains("send " + words) }
        await engine.says()
        try await sending.value
        await engine.say(.textDelta(id: "reply-" + words, "Good morning."), .turnEnded(.endTurn, usage: nil))
        _ = await underwaySoon { !talk.busy }
    }
}
