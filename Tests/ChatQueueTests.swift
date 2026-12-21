import Foundation

extension Tests {
    /// The queued messages over the composer: Edit takes one back, Send Now stops the turn and sends it alone, and
    /// the order can change; and what the composer held is kept with the chat across a quit. Part of
    /// SHELLSTAR_TEST_ONLY=chatcommands.
    static func chatQueue(_ root: URL) async throws {
        let fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: "/Users/person/queue-project", model: "m") { _ in fake }
        func sent() async -> [String] { await fake.asked.filter { $0.hasPrefix("send") || $0 == "interrupt" } }
        try await conversation.send("Start")
        _ = await commandSoon { conversation.status == .working }
        for words in ["One", "Two", "Three"] {
            conversation.draft = words
            conversation.queue()
        }
        conversation.draft = "draft"
        conversation.editQueued(conversation.queued[1].id)
        check(conversation.queued.map(\.text) == ["One", "Three"] && conversation.draft == "Two\n\ndraft",
              "Edit takes a queued message back into the field, before what it holds: \(conversation.draft.debugDescription)")
        conversation.moveQueued(conversation.queued[1].id, to: 0)
        check(conversation.queued.map(\.text) == ["Three", "One"], "A queued message can go earlier")
        conversation.moveQueued(conversation.queued[0].id, to: 9)
        check(conversation.queued.map(\.text) == ["One", "Three"], "…or last, and no further")

        try await conversation.sendNow(conversation.queued[1].id)
        let stopped = await commandSoon { await sent() == ["send Start", "interrupt", "send Three"] }
        check(stopped && conversation.queued.map(\.text) == ["One"] && conversation.draft == "Two\n\ndraft",
              "Send Now stops the turn and sends that message alone; the others wait and the field keeps its words: \(await sent())")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        let after = await commandSoon { await sent().last == "send One" }
        check(after && conversation.queued.isEmpty, "The rest go at the end of that turn")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        conversation.draft = "Now"
        conversation.queue()
        try await conversation.sendNow(conversation.queued[0].id)
        let idle = await commandSoon { await sent().last == "send Now" }
        let interrupts = await sent().filter { $0 == "interrupt" }.count
        check(idle && interrupts == 1, "Send Now with no turn running sends at once and stops nothing")

        // What the composer holds is kept with the chat, and put back.
        let picture = root.appendingPathComponent("queue-picture.png")
        FileManager.default.createFile(atPath: picture.path, contents: Data([0x89, 0x50, 0x4E, 0x47]))
        conversation.draft = "Not sent yet"
        let button = ChatElement(line: "[Browser: button \"Sign In\" [t1:e7] · #signin · localhost:5173/login]", label: "button \"Sign In\"",
                                 host: "localhost:5173", ref: "t1:e7", selector: "#signin", page: "localhost:5173/login")
        conversation.attachments = [ChatAttachment(path: picture.path, kind: .image, name: "Pasted Image"),
                                    ChatAttachment(path: "/nowhere/gone.txt", kind: .file),
                                    ChatAttachment(path: "/nowhere/gone.png", kind: .element, element: button)]
        conversation.queued = [ChatQueuedMessage(text: "Then the tests")]
        guard let kept = KeptComposer(conversation) else { return check(false, "A composer with words is kept") }
        check(KeptComposer(ChatSessionController(harness: "claude", folder: "/x", model: "m") { _ in FakeChatEngine() }) == nil,
              "An empty composer keeps nothing")
        let store = Store(root.appendingPathComponent("queue-store"))
        let chat = KeptChat(folder: "/Users/person/queue-project", harness: "claude", model: "m",
                            session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d", surface: .chat, composer: kept)
        try store.keep(chats: [chat])
        let back = store.openChats().first?.composer
        check(back == kept && back?.draft.files.count == 3, "The composer's words, files and queue are written with the kept chat and read back")
        let later = ChatSessionController(harness: "claude", folder: "/Users/person/queue-project", model: "m") { _ in FakeChatEngine() }
        back?.restore(into: later)
        check(later.draft == "Not sent yet" && later.attachments.map(\.path) == [picture.path, ""]
              && later.attachments.first?.kind == .image && later.attachments.first?.title == "Pasted Image"
              && later.attachments.last?.element == button && later.queued.map(\.text) == ["Then the tests"],
              "Reopened, the composer has its words, the files that are still there, the element pointed at and its queue: \(later.attachments)")
        var huge = kept
        huge.draft.text = String(repeating: "x", count: KeptComposer.longest + 1)
        check(!KeptChat(folder: "/a", harness: "claude", model: "m", composer: huge).sound, "A kept composer the app could not have written is refused")
        await conversation.end()
    }
}
