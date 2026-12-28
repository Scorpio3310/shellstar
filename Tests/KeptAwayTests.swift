import AppKit
import Foundation

/// What stood unsent in chats, and on a project's page, whose folder wasn't there when the app started, as with a disk that is away.
/// They run with the page's checks (SHELLSTAR_TEST_ONLY=page).
extension Tests {
    static func keptAway(_ root: URL) async throws {
        try await keptAwayChats(root)
        try await keptAwayTerminal(root)
        try await keptAwayPage(root)
    }

    /// Words, a message that waits, and with `file` that file and a note on one of its lines.
    private static func unsent(_ name: String, file: String? = nil) -> KeptComposer? {
        let talk = ChatSessionController(harness: "claude", folder: "/x", model: "m") { _ in FakeChatEngine() }
        talk.draft = "Not sent, " + name
        talk.queued = [ChatQueuedMessage(text: "Then the tests, " + name)]
        if let file {
            var note = ChatLineNote(path: file, lines: [.init(text: "const total = 1")])
            note.words = "Why, " + name
            talk.attachments = [ChatAttachment(path: file, kind: .file), ChatAttachment(note)]
        }
        return KeptComposer(talk)
    }
    /// What the field of a chat in the Chat view holds, and what waits over it.
    private static func held(_ chat: OpenChat?) -> String {
        guard let talk = chat?.conversation else { return "no field" }
        return ([talk.draft] + talk.queued.map(\.text) + talk.notes.map(\.words) + talk.attachments.filter { $0.kind == .file }.map(\.title)).joined(separator: " | ")
    }
    private static func whole(_ name: String) -> String { "Not sent, \(name) | Then the tests, \(name) | Why, \(name) | cart.ts" }

    private static func keptAwayChats(_ root: URL) async throws {
        // The project's folder itself, and one that is a link to a folder elsewhere.
        for link in [false, true] {
            let how = link ? "a link: " : "", desk = try await LabelDesk(root, "kept-away-\(link)", fill: false), state = desk.state, world = desk.world, store = desk.store
            let shop = world.shop, file = shop + "/cart.ts", disk = world.root.path + "/disk", away = world.root.path + "/away"
            for number in 1 ... 7 { try world.claude(number, [.person("Chat \(number)"), .model("Yes.")], time: 1_797_400_000 + Double(number) * 100) }
            try world.claude(20, [.person("Elsewhere"), .model("Yes.")], in: world.notes)
            if link {
                try fm.moveItem(atPath: shop, toPath: disk)
                try fm.createSymbolicLink(atPath: shop, withDestinationPath: disk)
            }
            try "const total = 1\n".write(toFile: file, atomically: true, encoding: .utf8)
            func row(_ number: Int, _ surface: ChatSurface? = .chat, title: String? = nil, file: String? = nil) -> KeptChat {
                KeptChat(folder: shop, harness: "claude", model: large, session: SearchWorld.id(number), surface: surface, composer: unsent("\(number)", file: file), title: title)
            }
            let rows = [row(1, title: "The cart", file: file), row(2, file: file), row(3, nil), row(4), row(5, file: file), row(6, file: file), row(6), row(7)]
            try store.keep(chats: rows)
            func leave() throws { try fm.moveItem(atPath: link ? disk : shop, toPath: away) }
            func comeBack() throws { try fm.moveItem(atPath: away, toPath: link ? disk : shop) }
            func kept() async -> [KeptChat] {
                await state.remember()
                await state.settled()
                return store.openChats()
            }
            func numbers(_ list: [KeptChat]) -> [Int] { list.compactMap { $0.session.flatMap { Int($0.suffix(12)) } }.sorted() }
            func chat(_ number: Int) -> Chat { state.chats.first { $0.id == SearchWorld.id(number) } ?? Chat(id: SearchWorld.id(number), title: "Not listed", time: .now, harness: "claude") }
            func shown(_ number: Int) -> OpenChat? { state.terminals.shown.flatMap { $0.session == SearchWorld.id(number) ? $0 : nil } }

            try leave()
            state.restoreChats()
            check(await desk.soon { state.chatsRestored } && state.terminals.chats.isEmpty, "kept away: \(how)a chat whose folder isn't there at the start has no row")
            // Another chat changes the list that is written.
            await desk.open(world.notes)
            state.reopen(chat(20))
            var list = await kept()
            check(list.count == 9 && rows.allSatisfy(list.contains), "kept away: \(how)it stays written down with its words when the list changes: \(numbers(list))")

            // Opened while the folder is still away.
            await desk.open(shop)
            state.reopen(chat(1))
            list = await kept()
            check(shown(1) == nil && state.notice == LauncherError.missing.rawValue && list.contains(rows[0]), "kept away: \(how)opened with its folder away it isn't, as its file would be lost: \(state.notice)")
            state.reopen(chat(4))
            check(held(shown(4)) == "Not sent, 4 | Then the tests, 4", "kept away: \(how)one without files is there with its words all the same: \(held(shown(4)))")

            // The folder is there again, and the chat is opened from the project's page.
            try comeBack()
            state.look()
            _ = await desk.soon { state.available(shop) }
            await desk.open(shop)
            state.resume(chat(1))
            await state.settled()
            check(held(shown(1)) == whole("1"), "kept away: \(how)opened from the project's page a chat has its words, what waits, its note and its file: \(held(shown(1)))")
            check(shown(1).map(SidebarWords.title) == "Chat 1", "kept away: \(how)and the name the list has for it: \(shown(1).map(SidebarWords.title) ?? "none")")
            list = await kept()
            let one = list.filter { $0.session == SearchWorld.id(1) }
            check(numbers(list) == [1, 2, 3, 4, 5, 6, 6, 7, 20] && one.count == 1 && one[0].composer?.draft == rows[0].composer?.draft && one[0].composer?.queued.map(\.text) == ["Then the tests, 1"],
                  "kept away: \(how)it is written down once, with them: \(numbers(list)), \(one.map { $0.composer?.draft.text ?? "nothing" })")
            // As a chat that the harness lists and that was in the Chat view before.
            await desk.open(shop)
            var seen = chat(5)
            seen.inView = true
            state.goOn(with: seen)
            check(held(shown(5)) == whole("5") && shown(5).map(SidebarWords.title) == "Chat 5", "kept away: \(how)so has one that kept no name, by the list's: \(held(shown(5))), \(shown(5).map(SidebarWords.title) ?? "none")")

            // ⌘K and Show All.
            await desk.roll()
            func rolled(_ number: Int) -> RolledChat? { state.roll.chats.first { $0.chat.id == SearchWorld.id(number) } }
            guard let two = rolled(2), let three = rolled(3) else { return check(false, "kept away: \(how)the chats are in the lists") }
            state.go(toEarlier: two)
            check(held(shown(2)) == whole("2"), "kept away: \(how)from Go To…: \(held(shown(2)))")
            state.go(toEarlier: three)
            check(held(shown(3)) == "Not sent, 3 | Then the tests, 3", "kept away: \(how)one that was in its terminal has them in the Chat view: \(held(shown(3)))")
            await desk.open(shop)
            state.show(.chats)
            state.resume(chat(6))
            await state.settled()
            let both = state.terminals.chats.filter { $0.session == SearchWorld.id(6) }
            check(both.map(held) == [whole("6"), "Not sent, 6 | Then the tests, 6"] && shown(6) != nil, "kept away: \(how)from Show All, of a conversation that two chats had both: \(both.map(held))")

            // Closed, it is gone as any other. Hidden or not opened, it is there at the next start.
            if let last = shown(6) { state.requestClose(last); state.confirmClose() }
            state.hide(desk.note(chat(7), in: shop))
            await state.settled()
            list = await kept()
            check(numbers(list) == [1, 2, 3, 4, 5, 6, 7, 20], "kept away: \(how)closed, one doesn't come back: \(numbers(list))")
            state.freeze()
            state.terminals.endAll()
            state.thaw()
            check(numbers(state.keepable()) == [1, 2, 3, 4, 5, 6, 7, 20] && !state.terminals.chats.contains { $0.session == SearchWorld.id(7) }, "kept away: \(how)a quit that was called off lists nothing twice: \(numbers(state.keepable()))")
            await desk.end()
            try store.keep(chats: list)
            let catalog = state.catalog, next = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in catalog }, services: inert)
            next.terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
            next.restoreChats()
            _ = await desk.soon { next.chatsRestored }
            check(held(next.terminals.chats.first { $0.session == SearchWorld.id(7) }) == "Not sent, 7 | Then the tests, 7", "kept away: \(how)one that wasn't opened is listed at the next start, with its words")
            for chat in next.terminals.chats { next.terminals.close(chat) }
            await next.settled()
        }

        // Continue takes the last of them, and Settings' switch forgets them.
        let desk = try await LabelDesk(root, "kept-away-continue", fill: false), state = desk.state, shop = desk.world.shop, away = desk.world.root.path + "/away"
        let rows = (1 ... 2).map { KeptChat(folder: shop, harness: "claude", model: large, session: SearchWorld.id($0), surface: .chat, composer: unsent("\($0)"), title: "The cart \($0)") }
        try desk.store.keep(chats: rows)
        try fm.moveItem(atPath: shop, toPath: away)
        state.restoreChats()
        _ = await desk.soon { state.chatsRestored }
        try fm.moveItem(atPath: away, toPath: shop)
        await desk.open(shop)
        state.continueLast()
        check(held(state.terminals.shown) == "Not sent, 2 | Then the tests, 2" && state.terminals.chats.count == 1, "kept away: Continue goes on with the last of them: \(held(state.terminals.shown))")
        check(state.terminals.shown.map(SidebarWords.title) == "The cart 2", "kept away: by the name it had, where no list has one: \(state.terminals.shown.map(SidebarWords.title) ?? "none")")
        state.setRestoresChats(false)
        await state.settled()
        state.setRestoresChats(true)
        await state.settled()
        await state.remember()
        await state.settled()
        check(desk.store.openChats().map(\.session) == [SearchWorld.id(2)], "kept away: with open chats no longer kept the others are forgotten: \(desk.store.openChats().count)")
        await desk.end()
    }

    /// A chat that was in its terminal, with words from the Chat view, goes on there in its own row.
    private static func keptAwayTerminal(_ root: URL) async throws {
        let mac = try await PageMac(root, "kept-away-terminal", projects: ["shop"]), state = mac.state, away = mac.root.path + "/away", id = SearchWorld.id(1)
        try state.store.keep(chats: [KeptChat(folder: mac.path("shop"), harness: "claude", model: large, session: id, composer: unsent("1"))])
        try fm.moveItem(atPath: mac.path("shop"), toPath: away)
        state.restoreChats()
        for _ in 0 ..< 2000 where !state.chatsRestored { try await Task.sleep(for: .milliseconds(5)) }
        try fm.moveItem(atPath: away, toPath: mac.path("shop"))
        mac.open("shop")
        state.launch("resume", chat: id, tool: "claude", topic: "The cart")
        await state.settled()
        let row = state.terminals.chats.first
        check(state.terminals.chats.count == 1 && row?.surface == .terminal && row?.dormant == false && row?.session == id && row.map(SidebarWords.title) == "The cart" && row?.heldComposer?.draft.text == "Not sent, 1"
              && row?.heldComposer?.queued.map(\.text) == ["Then the tests, 1"], "kept away: resumed in its terminal a chat keeps the words for the Chat view, in one row: \(state.terminals.chats.count), \(row?.heldComposer?.draft.text ?? "nothing"), \(state.notice)")
        await mac.end()
    }

    /// A file of the project's that was added to what is written on its page.
    private static func keptAwayPage(_ root: URL) async throws {
        let mac = try await PageMac(root, "kept-away-page", projects: ["shop"]), state = mac.state, away = mac.root.path + "/away", file = mac.path("shop") + "/cart.ts"
        try "const total = 1\n".write(toFile: file, atomically: true, encoding: .utf8)
        var composer = unsent("1", file: file)!
        composer.queued = []
        try state.store.keep(drafts: [KeptDraft(folder: mac.path("shop"), composer: composer)])
        try fm.moveItem(atPath: mac.path("shop"), toPath: away)
        state.restoreDrafts()
        mac.open("shop")
        state.keepDrafts()
        await state.settled()
        check(state.store.drafts().first?.composer == composer, "kept away: what was written on a project's page stays kept with its file while the folder is away")
        try fm.moveItem(atPath: away, toPath: mac.path("shop"))
        mac.open("shop")
        check(held(state.draft) == "Not sent, 1 | Why, 1 | cart.ts", "kept away: and is there when the folder is: \(held(state.draft))")
        await mac.end()
    }
}
