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
        // One that is on its way, or that the model hasn't said a word to, would be kept with what waits.
        _ = await commandSoon { conversation.underway == nil }
        await fake.say(.textDelta(id: "now", "On it"))
        _ = await commandSoon { conversation.wordless == nil }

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
        try chatQueueKeptSize(root, chat: chat)
        await conversation.end()
    }
}

extension Tests {
    /// Long pastes left in composers keep the list of chats small enough to be read back, and a list that cannot be
    /// read is put aside rather than written over.
    @MainActor static func chatQueueKeptSize(_ root: URL, chat: KeptChat) throws {
        // A composer keeps no more than its budget of words: the draft's, cut where the budget ends, then each queued
        // message that fits whole.
        let pasted = ChatSessionController(harness: "claude", folder: "/Users/person/queue-project", model: "m") { _ in FakeChatEngine() }
        pasted.draft = String(repeating: "€", count: 100_000)
        pasted.queued = [ChatQueuedMessage(text: "Then the tests")]
        let cut = KeptComposer(pasted)
        check(cut.map { pasted.draft.hasPrefix($0.draft.text) && $0.draft.text.utf8.count > KeptComposer.budget - 3
                        && $0.draft.text.utf8.count <= KeptComposer.budget && $0.queued.isEmpty && $0.sound } == true,
              "A long paste in the draft is kept up to the composer's budget: \(cut?.draft.text.utf8.count ?? -1) bytes")
        pasted.draft = String(repeating: "€", count: 80_000)
        pasted.queued = [ChatQueuedMessage(text: String(repeating: "log line\n", count: 5_000)), ChatQueuedMessage(text: "Then the tests")]
        let fitted = KeptComposer(pasted)
        check(fitted?.draft.text == pasted.draft && fitted?.queued.map(\.text) == ["Then the tests"],
              "A queued message is kept whole or not at all, and the ones after it that fit are kept: \(fitted?.queued.count ?? -1) queued")

        // A full list of chats, each with a composer at its most, written in a way that is long in JSON: the list
        // stays within its size, every chat comes back, and the composers that fit with them.
        let store = Store(root.appendingPathComponent("queue-store-size"))
        var long = chat.composer!
        long.draft.text = String(repeating: "\u{1}", count: KeptComposer.longest)
        let many = (0 ..< Store.mostChats).map { _ in KeptChat(folder: chat.folder, harness: "claude", model: "m", session: chat.session, surface: .chat, composer: long) }
        try store.keep(chats: many)
        let written = (try? Data(contentsOf: store.file(Store.chats)).count) ?? 0
        let back = store.openChats()
        check(written <= Store.chatsWritten && back.count == Store.mostChats && back.contains { $0.composer == long }
              && back.contains { $0.composer == nil } && back.allSatisfy { $0.session == chat.session },
              "A list too long for its size leaves out the largest composers, and keeps every chat: \(written) bytes, \(back.count) chats")

        // More chats than the list takes: the newest stay, and of the others those that hold something unsent, whenever they began.
        let row = Array(0 ..< 30)
        check(PickerState.mostKept(row, most: 24, worth: { _ in 0 }) == Array(6 ..< 30)
              && PickerState.mostKept(row, most: 24, worth: { $0 < 3 ? 2 : 0 }) == [0, 1, 2] + Array(9 ..< 30)
              && PickerState.mostKept(row, most: 24, worth: { $0 == 3 ? 2 : 1 }) == [3] + Array(7 ..< 30)
              && PickerState.mostKept(row, most: 24, worth: { $0 < 4 ? 1 : 0 }) == [0, 1, 2, 3] + Array(10 ..< 30)
              && PickerState.mostKept(row, most: 24, worth: { _ in 2 }) == Array(6 ..< 30)
              && PickerState.mostKept(Array(row.prefix(24)), most: 24, worth: { _ in 0 }) == Array(0 ..< 24),
              "Of more chats than are kept, those without anything unsent are left out, the oldest first and those from last time before the others")

        // A list from before there was a size, longer than the old 1 MiB, is read back whole.
        var older = long
        older.queued = Array(repeating: KeptComposer.Message(text: long.draft.text), count: 3)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let old = try encoder.encode([KeptChat(folder: chat.folder, harness: "claude", model: "m", session: chat.session, surface: .chat, composer: older)])
        try old.write(to: store.file(Store.chats))
        check(old.count > 1 << 20 && store.openChats().first?.composer == older, "A list longer than 1 MiB is read back: \(old.count) bytes")

        // Entries that are not sound are passed over one by one; of a composer that is not sound only what isn't is left out.
        var crowded = chat.composer!
        crowded.queued = Array(repeating: KeptComposer.Message(text: "again"), count: KeptComposer.most + 1)
        let bare = KeptChat(folder: chat.folder, harness: "claude", model: "m", session: chat.session, surface: .chat)
        var mixed = try JSONSerialization.jsonObject(with: encoder.encode([crowded].map {
            KeptChat(folder: chat.folder, harness: "claude", model: "m", session: chat.session, surface: .chat, composer: $0)
        })) as! [Any]
        mixed.insert(["folder": 5, "harness": "claude"] as [String: Any], at: 0)
        try JSONSerialization.data(withJSONObject: mixed).write(to: store.file(Store.chats))
        var fewer = bare
        fewer.composer = chat.composer
        fewer.composer?.queued = Array(crowded.queued.prefix(KeptComposer.most))
        check(store.openChats() == [fewer], "An entry that cannot be read is passed over, and of a composer with a message too many only that is left out: \(store.openChats())")

        // A list that cannot be read is not written over by the next one: it is put aside.
        try "not json".write(to: store.file(Store.chats), atomically: true, encoding: .utf8)
        let none = store.openChats()
        try store.keep(chats: [bare])
        let aside = try? String(contentsOf: store.file(Store.chatsUnread), encoding: .utf8)
        check(none.isEmpty && aside == "not json" && store.openChats() == [bare],
              "A list that cannot be read counts as none and is put aside, and the next list is written beside it")
    }
}
