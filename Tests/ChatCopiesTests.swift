import Foundation

// A file from elsewhere for a chat that is kept to its project (ChatCopies.swift): the harness gets a copy it can read, the
// project and the person's own file stay as they are, and the copy goes with the chat. Part of SHELLSTAR_TEST_ONLY=fence.

extension Tests {
    static func givenCopies(_ root: URL) async throws {
        let base = root.appendingPathComponent("given")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        try await givenPlaces(base.appendingPathComponent("places"))
        try await givenToEach(base.appendingPathComponent("each"))
        try await givenInWindow(base.appendingPathComponent("window"))
        try givenSwept(base.appendingPathComponent("swept"))
    }

    private static func soon(_ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + .seconds(20)
        while clock.now < end {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await done()
    }
    private static func put(_ words: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(words.utf8).write(to: url)
    }
    private static func words(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }
    private static func mode(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path))?[.posixPermissions] as? Int }

    /// Where the copies lie, and that nobody else can read them.
    private static func givenPlaces(_ base: URL) async throws {
        let shop = base.appendingPathComponent("shop"), docs = base.appendingPathComponent("docs"), copy = base.appendingPathComponent("shop-worktrees/fix")
        for folder in [shop, docs] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            await fenceGit(["init", "-q", folder.path], in: base, home: base)
        }
        await fenceGit(["commit", "-q", "--allow-empty", "-m", "one"], in: shop, home: base)
        await fenceGit(["worktree", "add", "-q", "-b", "fix", copy.path], in: shop, home: base)
        check(fm.fileExists(atPath: copy.path + "/.git") && ChatCopies.place(copy.path) == ChatCopies.place(shop.path) && ChatCopies.place(docs.path) != ChatCopies.place(shop.path),
              "A project has one place for copies, and its worktrees have the same")
        // A folder that says it is a worktree of the project, as one that came with a download could.
        let forged = base.appendingPathComponent("forged")
        try fm.createDirectory(at: forged, withIntermediateDirectories: true)
        try fm.copyItem(at: copy.appendingPathComponent(".git"), to: forged.appendingPathComponent(".git"))
        check(Git.place(for: forged.path)?.data == Git.place(for: copy.path)?.data && ProjectInstructions.owner(forged.path) == forged.path && ChatCopies.place(forged.path) != ChatCopies.place(shop.path)
              && Fence.real(ProjectInstructions.owner(copy.path)) == Fence.real(shop.path), "One that only says it is a worktree of it has neither its copies nor its instructions")
        let copies = ChatCopies(root: base.appendingPathComponent("settings/attached")), chat = UUID()
        let one = copies.folder(shop.path, harness: "claude", session: "a", chat: chat).path, other = copies.folder(shop.path, harness: "codex", session: "a", chat: chat).path
        check(one != other && one.hasPrefix(base.path + "/settings/" + ChatCopies.place(shop.path) + "/") && copies.folder(shop.path, harness: "claude", session: nil, chat: chat).lastPathComponent == "new-" + chat.uuidString,
              "A conversation has its own folder there")
        // The rule that lets the chats of the project read them, and those of no other.
        let home = base.appendingPathComponent("home").path
        func profile(_ project: String) throws -> String {
            try Fence.profile(FencePlan(project: project, cache: base.appendingPathComponent("cache").path, tag: "t", harness: "claude", home: home, account: home, path: [], developer: nil))
        }
        let rule = "(subpath \"" + Fence.real(home) + "/.config/shellstar/" + ChatCopies.place(shop.path) + "\")"
        let mine = try profile(shop.path), worktree = try profile(copy.path), foreign = try [docs, forged].map { try profile($0.path) }
        let told = "/instructions/" + Recipe.digest(ProjectInstructions.owner(copy.path))
        check(mine.contains(rule) && worktree.contains(rule) && worktree.contains(told) && !foreign.contains { $0.contains(rule) || $0.contains(told) },
              "The fence lets the project's chats read them, a worktree's too, and no other folder's")

        let desk = base.appendingPathComponent("Desktop")
        try put("mine", desk.appendingPathComponent("notes.txt"))
        chmod(desk.path + "/notes.txt", 0o644)
        let made = try LooseFiles.bring(desk.path + "/notes.txt", named: "notes.txt", into: one, aside: true)
        check(made.path == one + "/notes.txt" && words(made.path) == "mine" && mode(made.path) == 0o600 && mode(one) == 0o700 && mode((one as NSString).deletingLastPathComponent) == 0o700
              && mode(copies.root.path) == 0o700, "A copy is the person's alone, and so are the folders it lies in")
        check(try LooseFiles.bring(desk.path + "/notes.txt", named: "notes.txt", into: one, known: made, aside: true) == made, "The same file goes as the same copy")
        try put("changed", desk.appendingPathComponent("notes.txt"))
        check(try LooseFiles.bring(desk.path + "/notes.txt", named: "notes.txt", into: one, known: made, aside: true).name == "notes 2.txt", "One that changed since goes as it is now")
        check(Fence.isKey("/h/.ssh/id_x", home: "/h", account: "/h") && Fence.isKey("/h/.config/shellstar/settings.json", home: "/h", account: "/h")
              && !Fence.isKey("/h/.config/shellstar/attachments/a.png", home: "/h", account: "/h") && !Fence.isKey("/h/.config/shellstar/attached/later/a", home: "/h", account: "/h")
              && !Fence.isKey("/h/Desktop/id_x", home: "/h", account: "/h"), "A key is told by its place")
        var refused = ""
        do { _ = try LooseFiles.bring(Fence.home + "/.ssh/shellstar-check", named: "shellstar-check", into: one, aside: true) } catch { refused = error.words }
        check(refused.contains("where keys are kept") && !fm.fileExists(atPath: one + "/shellstar-check"), "and no copy of one is made: \(refused)")
    }

    /// What each harness is given, and what the composer says before.
    private static func givenToEach(_ base: URL) async throws {
        let shop = base.appendingPathComponent("shop"), desk = base.appendingPathComponent("Desktop"), aside = base.appendingPathComponent("settings/attached/p/c").path
        try put("here", shop.appendingPathComponent("here.txt"))
        try put("mine", desk.appendingPathComponent("notes.txt"))
        try put("png", desk.appendingPathComponent("label.png"))
        try put("x", desk.appendingPathComponent("src/a.ts"))
        func file(_ name: String, in folder: URL) -> ChatAttachment { ChatAttachment(path: folder.appendingPathComponent(name).path, kind: name.hasSuffix("png") ? .image : .file) }
        func talk(_ harness: String, _ vision: ChatVision = .sees) -> ChatSessionController {
            let conversation = ChatSessionController(harness: harness, folder: shop.path, model: "m") { _ in FakeChatEngine(harness: harness) }
            conversation.vision = vision
            conversation.keptTo = { KeptFiles(readable: [shop.path, aside], into: aside, tells: false, aside: true) }
            return conversation
        }
        func given(_ conversation: ChatSessionController) -> [String] {
            conversation.transcript.turns.flatMap(\.items).lazy.compactMap { if case .user(let message) = $0.content { message.attachments.map(\.path) } else { nil } }.first ?? []
        }
        let before = try fm.subpathsOfDirectory(atPath: shop.path).sorted()
        for harness in Fence.harnesses.keys.sorted() {
            let conversation = talk(harness, .blind)
            try await conversation.send("Read", attachments: [file("notes.txt", in: desk), file("here.txt", in: shop), file("label.png", in: desk)])
            _ = await soon { !given(conversation).isEmpty }
            let paths = given(conversation)
            check(paths.count == 3 && paths[0].hasPrefix(aside + "/notes") && words(paths[0]) == "mine" && paths[1] == shop.path + "/here.txt" && paths[2].hasPrefix(aside + "/label") && words(paths[2]) == "png",
                  "\(harness) gets a file and a picture from elsewhere where it can read them, and the project's own as it is: \(paths.map { $0.replacingOccurrences(of: base.path, with: "") })")
            await conversation.end()
        }
        check(try fm.subpathsOfDirectory(atPath: shop.path).sorted() == before && words(desk.path + "/notes.txt") == "mine", "Nothing is put into the project, and the person's own files stay")

        // Before it goes.
        let claude = talk("claude"), codex = talk("codex")
        await claude.attach([desk.appendingPathComponent("notes.txt")])
        check(claude.copying == "notes.txt goes as a copy: the chat can't change your file.", "The composer says that it is a copy: \(claude.copying ?? "nothing")")
        claude.add([file("label.png", in: desk), file("here.txt", in: shop)])
        check(claude.copying == "notes.txt goes as a copy: the chat can't change your file.", "but not of a picture that goes in the message, nor of the project's file")
        codex.add([file("notes.txt", in: desk), file("label.png", in: desk)])
        check(codex.copying == "2 files go as copies: the chat can't change yours.", "Codex opens pictures itself, so that is a copy too: \(codex.copying ?? "nothing")")
        // So does Copilot CLI, though the picture comes with the message.
        let copilot = talk("copilot"), shown = try await copilot.brought([file("label.png", in: desk)]).first?.path ?? ""
        check(shown.hasPrefix(aside + "/label") && words(shown) == "png", "Copilot CLI is given a picture where it can open it: \(shown.replacingOccurrences(of: base.path, with: ""))")
        codex.attachments = [ChatAttachment(path: ChatAttachments.folder.path + "/pasted.png", kind: .image, name: "Pasted Image")]
        check(codex.copying == nil, "A pasted picture is the app's already, and no file of the person's")
        claude.keptTo = { nil }
        check(claude.copying == nil, "Without the fence the chat reads the person's own")
        claude.attachments = []
        codex.attachments = []
        await codex.attach([desk.appendingPathComponent("src"), desk.appendingPathComponent("notes.txt")])
        check(codex.attachments.map(\.path) == [desk.path + "/notes.txt"] && codex.attachmentNote?.hasPrefix("src is a folder outside this project") == true,
              "A folder from elsewhere is not added, and says so at once; the file beside it is: \(codex.attachmentNote ?? "nothing")")
        // A link in the project that leads out of it: a chat could have left it there, under a name of the project's.
        symlink(desk.path + "/notes.txt", shop.path + "/readme.txt")
        codex.attachments = []
        await codex.attach([shop.appendingPathComponent("readme.txt")])
        check(codex.attachments.isEmpty && codex.attachmentNote?.hasPrefix("readme.txt is a link that leads out") == true, "Nor is a link that leads out of the project: \(codex.attachmentNote ?? "nothing")")
        var why = ""
        do { try await codex.send("Read", attachments: [ChatAttachment(path: shop.path + "/readme.txt", kind: .file)]) } catch { why = chatWords(error) }
        check(why.hasPrefix("readme.txt is a link that leads out") && !fm.fileExists(atPath: aside + "/readme.txt"), "also when it goes another way: \(why)")
        symlink(desk.path + "/label.png", shop.path + "/shot.png")
        why = ""
        do { try await claude.send("Look", attachments: [ChatAttachment(path: shop.path + "/shot.png", kind: .image)]) } catch { why = chatWords(error) }
        claude.keptTo = { KeptFiles(readable: [shop.path, aside], into: aside, tells: false, aside: true) }
        let free = why
        do { try await claude.send("Look", attachments: [ChatAttachment(path: shop.path + "/shot.png", kind: .image)]) } catch { why = chatWords(error) }
        check(free.isEmpty && why.hasPrefix("shot.png is a link that leads out"), "and for a picture that the app itself would open: \(free) \(why)")
        // Written by the person while the first one's turn is still to begin, or runs: they hear it at once, and the words stay in the field.
        let shot = ChatAttachment(path: shop.path + "/shot.png", kind: .image)
        let starts = talk("claude")
        starts.startRefusal = { try? await Task.sleep(for: .milliseconds(300)); return nil }
        starts.draft = "First"
        Task.immediate { await starts.asked { try await starts.enter() } }
        for (chat, when) in [(claude, "behind another message"), (starts, "while the harness starts")] {
            (chat.draft, chat.attachments) = ("Look", [shot])
            await chat.asked { try await chat.enter() }
            check(chat.refusal?.hasPrefix("shot.png is a link that leads out") == true && chat.draft == "Look" && chat.attachments.map(\.path) == [shot.path] && !chat.queued.contains { $0.text == "Look" },
                  "The person hears it at once, \(when), and the words stay in the field: \(chat.refusal ?? "nothing"), \(chat.draft), \(chat.queued.map(\.text))")
        }
        // One that a link was put in the place of while it waited: it comes back as it is to go, with why, and isn't sent.
        await starts.end()
        let stand = FakeChatEngine(harness: "claude"), waits = ChatSessionController(harness: "claude", folder: shop.path, model: "m") { _ in stand }
        waits.keptTo = { KeptFiles(readable: [shop.path, aside], into: aside, tells: false, aside: true) }
        try await waits.send("First")
        _ = await soon { waits.busy && waits.underway == nil }
        try "png".write(toFile: shop.path + "/mine.png", atomically: true, encoding: .utf8)
        waits.queued = [ChatQueuedMessage(text: "Then look", attachments: [ChatAttachment(path: shop.path + "/mine.png", kind: .image)])]
        unlink(shop.path + "/mine.png")
        symlink(desk.path + "/label.png", shop.path + "/mine.png")
        await stand.say(.turnEnded(.endTurn, usage: nil))
        _ = await soon { waits.draft == "Then look" }
        let went = await stand.asked.filter { $0.hasPrefix("send") }
        check(waits.draft == "Then look" && waits.attachments.count == 1 && waits.queued.isEmpty && waits.notice?.hasPrefix("mine.png is a link that leads out") == true && went == ["send First"],
              "One that waited comes back with why as it is to go, and isn't sent: \(waits.draft), \(waits.notice ?? "no word"), \(went)")
        unlink(shop.path + "/mine.png")
        await waits.end()
        unlink(shop.path + "/shot.png")
        why = ""
        do { _ = try LooseFiles.bring(shop.path + "/readme.txt", named: "readme.txt", into: aside, aside: true, inside: shop.path) } catch { why = error.words }
        check(why.hasPrefix("readme.txt is a link that leads out"), "and when it leads there only as it is opened")
        unlink(shop.path + "/readme.txt")
        codex.attachments = [file("notes.txt", in: desk)]
        await codex.attach([shop])
        check(codex.attachments.count == 2, "One of the project's can be")

        // The first message of a chat that begins in a terminal, as a word of its start.
        let first = talk("claude")
        first.draft = "Read these"
        first.attachments = [file("notes.txt", in: desk), file("label.png", in: desk), file("here.txt", in: shop)]
        let said = try await first.givenFirstMessage() ?? ""
        check(said.contains(aside + "/notes") && said.contains(aside + "/label") && said.contains(shop.path + "/here.txt") && !said.contains(desk.path) && first.firstMessage?.contains(desk.path) == true,
              "A first message for a terminal has the copies' paths, a picture's too: \(said.replacingOccurrences(of: base.path, with: ""))")

        // The same for paths that are typed in a terminal.
        let kept = KeptFiles(readable: [shop.path, aside], into: aside + "-terminal", tells: false, aside: true)
        let typed = await LooseFiles.given(["Desktop/notes.txt", "shop/here.txt", "Desktop/src", "Desktop/label.png"].map(base.appendingPathComponent), for: kept, known: [:])
        check(typed.urls.map(\.path) == [aside + "-terminal/notes.txt", shop.path + "/here.txt", aside + "-terminal/label.png"] && typed.copies.count == 2
              && typed.words?.contains("src is a folder outside this project") == true && typed.words?.contains("2 files go as copies") == true, "In a terminal the copies' paths are typed, and the window says so: \(typed.words ?? "nothing")")
        let again = await LooseFiles.given([desk.appendingPathComponent("notes.txt")], for: kept, known: typed.copies)
        check(again.urls.map(\.path) == [aside + "-terminal/notes.txt"], "Dropped again, the same copy is")
    }

    /// The window: which chats get copies and where, what becomes of them, and the tasks for the night.
    private static func givenInWindow(_ base: URL) async throws {
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let bench = try TerminalBench(base), picker = bench.picker, terminals = bench.terminals, desk = base.appendingPathComponent("Desktop")
        var sent: [ChatUserMessage] = []
        terminals.chatMode.engine = { _, _ in GivenEngine { message in await MainActor.run { sent.append(message) } } }
        let folder = try bench.project("shop", "")
        try put("mine", desk.appendingPathComponent("notes.txt"))
        try put("draft", folder.appendingPathComponent("draft.txt"))
        picker.choose(folder.path)
        picker.pickModel(large)
        await picker.settled()
        func open(_ choice: Fence.Setting.Choice) -> OpenChat {
            picker.openInChat(in: folder.path, model: large, tool: "claude", engine: picker.engine, switches: NetSwitches(), fence: Fence.Setting(choice, also: ["/opt/lib"]), quietly: false)
        }
        let chat = open(.keep), free = open(.off)
        guard let conversation = chat.conversation else { return check(false, "The chat is in the Chat view") }
        _ = await soon { conversation.running }
        let kept = conversation.keptTo()
        check(kept?.aside == true && kept?.readable.prefix(2) == [folder.path, "/opt/lib"] && kept?.into.hasPrefix(bench.store.file(ChatCopies.name).path + "/") == true && free.conversation?.keptTo() == nil,
              "A project's chat that is kept to it gets copies aside, in the app's own folder; one that is not gets none")
        try await conversation.send("Read this", attachments: [ChatAttachment(path: desk.path + "/notes.txt", kind: .file)])
        let copy = sent.first?.attachments.first?.path ?? ""
        check(copy.hasPrefix(kept!.into + "/") && words(copy) == "mine" && !fm.fileExists(atPath: folder.path + "/notes.txt"), "The harness is given the copy, and the project gets nothing: \(copy)")
        // The conversation is gone from its harness's records, and the copies with it.
        let session = conversation.session ?? ""
        terminals.close(chat)
        picker.forget([ViewChat(folder: folder.path, harness: "claude", session: session, title: "x", time: .now)])
        await picker.settled()
        check(!session.isEmpty && !fm.fileExists(atPath: copy), "When the conversation is gone, so are its copies")
        terminals.close(free)

        // A task for the night: its files are copied as it goes on the list.
        let new = open(.keep)
        guard let composer = new.conversation else { return check(false, "A new chat has a composer") }
        composer.draft = "Look at this"
        composer.attachments = [ChatAttachment(path: desk.path + "/notes.txt", kind: .file), ChatAttachment(path: folder.path + "/draft.txt", kind: .file)]
        picker.runLater(new)
        check(await soon { picker.later.list.tasks.count == 1 } && composer.draft.isEmpty && composer.attachments.isEmpty, "A task with files goes on the list")
        guard let task = picker.later.list.tasks.first else { return }
        try fm.removeItem(at: desk.appendingPathComponent("notes.txt"))
        try fm.removeItem(at: folder.appendingPathComponent("draft.txt"))
        let night = task.files(in: .init(top: "/nowhere", folder: "/nowhere", branch: "later/x", base: "x"))
        check(night.map { words($0.path) } == ["mine", "draft"] && night.allSatisfy { mode($0.path) == 0o600 && $0.path.hasPrefix(ChatCopies(bench.store).folder(task.id).path) },
              "In the night they are there, also when the person's own are gone, and one of the project's that git does not have: \(night.map(\.path))")
        sent = []
        check(await LaterWindowChat(picker, new).send("Go", night), "The task's message goes")
        let paths = sent.first?.attachments.map(\.path) ?? []
        check(paths.map { words($0) } == ["mine", "draft"] && paths.allSatisfy { !$0.contains("/later/") }, "with copies where its chat can read them: \(paths)")
        // One that an earlier run of the app left there goes as well.
        try put("x", ChatCopies(bench.store).folder(UUID()).appendingPathComponent("a.txt"))
        picker.later.remove(task.id)
        check(!fm.fileExists(atPath: bench.store.file(ChatCopies.name).path + "/later") && paths.allSatisfy(fm.fileExists), "Off the list, the task's are gone, and its chat's stay")
        terminals.close(new)

        // A folder from elsewhere, for a chat that could read it.
        let other = open(.off)
        guard let field = other.conversation else { return check(false, "Another chat has a composer") }
        field.draft = "Look in there"
        field.attachments = [ChatAttachment(path: desk.path, kind: .file)]
        picker.runLater(other)
        check(await soon { field.refusal != nil } && field.refusal?.hasPrefix("Desktop is a folder outside this project") == true && field.draft == "Look in there" && picker.later.list.tasks.isEmpty,
              "A task can't take a folder from elsewhere along, and the words stay: \(field.refusal ?? "nothing")")
        terminals.close(other)
        await terminals.closeAll()
    }

    /// What goes by itself, and when.
    private static func givenSwept(_ base: URL) throws {
        let copies = ChatCopies(root: base.appendingPathComponent("attached")), now = Date(), task = UUID(), gone = UUID(), fresh = UUID()
        func make(_ path: String, days: Double) throws {
            let folder = copies.root.appendingPathComponent(path)
            try put("x", folder.appendingPathComponent("a.txt"))
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: folder.path)
        }
        let known = ChatCopies.key("claude", "a")
        for (path, days) in [("p/\(known)", 90), ("p/old", 31), ("p/new", 29), ("q/old", 31), ("later/\(task.uuidString)", 90), ("later/\(gone.uuidString)", 2), ("later/\(fresh.uuidString)", 0.5)] { try make(path, days: days) }
        copies.sweep(known: [known], tasks: [task], now: now)
        func names(_ folder: String) -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: copies.root.appendingPathComponent(folder).path)) ?? []) }
        check(names("p") == [known, "new"] && names("q").isEmpty && !fm.fileExists(atPath: copies.root.path + "/q") && names("later") == [task.uuidString, fresh.uuidString],
              "Copies of a conversation the app knows stay, others for a month; and a task's while it is on the list: \(names("p")) \(names("later"))")
        copies.forget("claude", "a")
        check(names("p") == ["new"], "A conversation's go with it")
    }
}

/// An engine that hands on what it is sent.
actor GivenEngine: ChatEngine {
    nonisolated let harness = "claude"
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let took: @Sendable (ChatUserMessage) async -> Void
    init(_ took: @escaping @Sendable (ChatUserMessage) async -> Void) { self.took = took; (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self) }
    /// It keeps the id that it is given, as Claude Code does. With one of its own, said a moment late, the copies lay under the first.
    func start(_ start: ChatStart) async throws { continuation.yield(.session(id: start.named ?? UUID().uuidString.lowercased(), model: start.model, permission: start.permission)) }
    func send(_ message: ChatUserMessage) async throws { await took(message) }
    func interrupt() async {}
    func respond(to approval: String, with option: ChatApproval.Option) async throws {}
    func answer(_ question: String, with answers: [[String]]) async throws {}
    func setModel(_ model: String) async throws {}
    func setPermission(_ permission: ChatPermission) async throws {}
    func stop() async { continuation.yield(.ended(error: nil)); continuation.finish() }
}
