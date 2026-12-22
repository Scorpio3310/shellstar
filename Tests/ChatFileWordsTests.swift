import Foundation

// What the chat shows as sent reaches the model (ChatFileWords.swift): in all ten harnesses a file is in the words, by what is
// in it or by its path. The words are the one thing each of them passes on as it is: Qwen Code 0.30.3 drops a link that leads
// out of its folder (seen in the VM), and the others make each something else of one. Part of SHELLSTAR_TEST_ONLY=acp.

extension Tests {
    static func acpFiles() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("acp-files-\(getpid())")
        scratch.append(base)
        try await filesReachAll(base.appendingPathComponent("reach"))
        try await filesRead(base.appendingPathComponent("read"))
        try filesSaidAgain()
        try await fileCard()
        filesSight()
    }

    private static func put(_ words: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(words.utf8).write(to: url)
    }

    /// What a harness surely passes on to its model of a message: the plain words, and nothing of a link or of a block.
    private static func surely(_ harness: String, _ message: ChatUserMessage, folder: String) throws -> String {
        switch harness {
        case "claude":
            var words = "", files: [String] = []
            for part in message.parts { switch part { case .text(let text): words = text; case .file(let path): files.append(path); case .image: break } }
            return ClaudeStreamEngine.prompt(words, mentioning: files)
        case "codex": return CodexAppServerEngine.input(message).compactMap(\.text).joined(separator: "\n")
        case "pi": return try PiRpcEngine.prompt(message, folder: folder)["message"]?.string ?? ""
        default: return try AcpEngine.prompt(message, agent: Acp.Agent()).compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n")
        }
    }

    private static func filesReachAll(_ base: URL) async throws {
        let shop = base.appendingPathComponent("shop"), desk = base.appendingPathComponent("Desktop"), aside = base.appendingPathComponent("aside").path
        let note = desk.appendingPathComponent("note.txt"), spaced = shop.appendingPathComponent("my notes č.txt"), ignored = shop.appendingPathComponent("ignored/plan.md")
        let long = desk.appendingPathComponent("long.txt"), sheet = desk.appendingPathComponent("sheet.pdf"), folder = shop.appendingPathComponent("src")
        try put("The word is saffron.\n", note)
        try put("The word is cardamom.\n", spaced)
        try put("The word is juniper.\n", ignored)
        try put("ignored/\n", shop.appendingPathComponent(".gitignore"))
        try put(String(repeating: "beans and milk\n", count: 3000) + "The word is sumac.", long)
        try Data([0x25, 0x50, 0x44, 0x46, 0x00, 0xff]).write(to: sheet)
        try put("x", folder.appendingPathComponent("a.ts"))
        let all = [note, spaced, ignored, long, sheet, folder].map { ChatAttachment(path: $0.path, kind: .file) }
        let harnesses = ["claude", "codex", "pi"] + AcpHarness.harnesses.sorted()
        check(harnesses.count == 10, "These are the ten of the Chat view: \(harnesses)")
        for harness in harnesses {
            for kept in [nil, KeptFiles(readable: [shop.path, aside], into: aside, tells: false, aside: true)] {
                let conversation = ChatSessionController(harness: harness, folder: shop.path, model: "m") { _ in FakeChatEngine(harness: harness) }
                conversation.keptTo = { kept }
                let given = await conversation.filled(try await conversation.brought(all)), message = ChatUserMessage(text: "What is the word?", attachments: given)
                let said = try surely(harness, message, folder: shop.path)
                func named(_ file: ChatAttachment) -> Bool { said.contains(file.path) || said.contains("@" + ClaudeStreamTools.relative(file.path, within: [shop.path])) }
                let lost = given.filter { !named($0) }.map(\.title)
                check(said.contains("What is the word?") && lost.isEmpty, "\(harness)\(kept == nil ? "" : ", kept to its folder,") is told of every file in the words: \(lost)")
                guard AcpHarness.harnesses.contains(harness) else { continue }
                check(["saffron", "cardamom", "juniper"].allSatisfy(said.contains) && !said.contains("sumac"),
                      "\(harness)\(kept == nil ? "" : ", kept to its folder,") has what is in the short ones, whatever they are called and wherever they are")
                let blocks = try AcpEngine.prompt(message, agent: Acp.Agent()).map { $0["type"]?.string ?? "" }
                check(blocks == ["text"], "and nothing goes as a link, which Goose, OpenCode and Hermes put into the request whole, however long: \(blocks)")
            }
        }
    }

    private static func filesRead(_ base: URL) async throws {
        let shop = base.appendingPathComponent("shop"), desk = base.appendingPathComponent("Desktop")
        try put("beans", shop.appendingPathComponent("notes.txt"))
        try put("a secret", desk.appendingPathComponent("else.txt"))
        let kept = KeptFiles(readable: [shop.path], into: base.appendingPathComponent("aside").path, tells: false, aside: true)
        func read(_ name: String, _ kept: KeptFiles?) async -> String? { await ChatFileWords.read(shop.appendingPathComponent(name).path, for: kept) }
        let before = await read("notes.txt", kept)
        check(before == "beans", "A kept chat's file is read")
        // The chat puts a link in its place, after it was looked at and before it goes.
        try fm.removeItem(at: shop.appendingPathComponent("notes.txt"))
        symlink(desk.path + "/else.txt", shop.path + "/notes.txt")
        let after = await read("notes.txt", kept), free = await read("notes.txt", nil)
        check(after == nil && free == "a secret", "One that leads out of the folder by then is not, where the chat is kept to it: \(after ?? "nothing")")
        try put(String(repeating: "x", count: ChatFileWords.most), shop.appendingPathComponent("most"))
        try put(String(repeating: "x", count: ChatFileWords.most + 1), shop.appendingPathComponent("more"))
        mkfifo(shop.path + "/pipe", 0o600)
        try Data([0xc3, 0x28]).write(to: shop.appendingPathComponent("latin"))
        try put("a\u{0}b", shop.appendingPathComponent("zero"))
        var none: [String] = []
        for name in ["more", "pipe", "latin", "zero", ".", "gone"] where await read(name, nil) != nil { none.append(name) }
        let most = await read("most", nil)?.count
        check(most == ChatFileWords.most && none.isEmpty, "Up to \(ChatFileWords.most) bytes of text are read, and nothing else: \(none)")
        check(ChatFileWords.words(Data("\u{FEFF}a\r\n b\r\n\r\n  ".utf8)) == "a\n b" && ChatFileWords.words(Data()) == "", "The words are the file's lines, without what is only for an editor")
    }

    /// A harness keeps the words, and the chat shows them again as they were written, with the files as files.
    private static func filesSaidAgain() throws {
        func file(_ path: String, _ words: String?) -> ChatAttachment { ChatAttachment(path: path, kind: .file, words: words) }
        let inner = ChatFileWords.section("/x/old.txt", "a\nb")
        let picture = ChatAttachment(path: "/p/shot.png", kind: .image, blind: true)
        for (name, message) in [
            ("a file", ChatUserMessage(text: "Read it", attachments: [file("/p/notes.txt", "beans\n\nmilk")])),
            ("a file alone", ChatUserMessage(text: "", attachments: [file("/p/my notes · 3 lines].txt", "beans")])),
            ("files of each kind", ChatUserMessage(text: "Read\n\nthem", attachments: [picture, file("/p/a.txt", "@/p/b.txt"), file("/p/empty.txt", ""), file("/p/sheet.pdf", nil)])),
            ("one that looks like a message with a file", ChatUserMessage(text: "Read it", attachments: [file("/p/log.txt", "Hello\n\n" + inner)])),
        ] {
            guard case .object(let first)? = try AcpEngine.prompt(message, agent: Acp.Agent()).first, let text = first["text"]?.string else { return check(false, "The message has words") }
            var wanted = message
            for index in wanted.attachments.indices { wanted.attachments[index].words = nil }
            let links = message.attachments.filter { $0.kind == .file && $0.words == nil }.map(\.path)
            check(ChatUserMessage.restored(text) == wanted && ChatUserMessage.restored(text, files: links) == wanted && ChatUserMessage.restored(text + "\n").attachments.count <= wanted.attachments.count,
                  "Said again, \(name) is what it was: \(ChatUserMessage.restored(text))")
        }
        let words = "Look at [File: /p/a.txt · 2 lines]\nand tell me"
        check(ChatUserMessage.restored(words) == ChatUserMessage(text: words) && ChatUserMessage.restored("[File: /p/a.txt · 9 lines]\nbeans") == ChatUserMessage(text: "[File: /p/a.txt · 9 lines]\nbeans"),
              "Words that only look like it stay words")
    }

    /// OpenCode asks for a file outside the project by the name of its folder, which for a copy is a number.
    private static func fileCard() async throws {
        let place = "/s/attached/6b09887132b2/02615bdb6f2a"
        let program = MadeProgram.acp(AcpScript.asking("opencode")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            program.say(#"{"jsonrpc":"2.0","id":1,"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"per_1","status":"pending","title":"\#(place)","kind":"read","#
                        + #""rawInput":{"filepath":"\#(place)/note.txt","parentDir":"\#(place)"},"locations":[{"path":"\#(place)/note.txt"}]},"options":[{"optionId":"once","kind":"allow_once","name":"Allow once"},{"optionId":"reject","kind":"reject_once","name":"Reject"}]}}"#)
            return true
        }
        let engine = AcpEngine(harness: "opencode") { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.pendingApproval != nil }
        let approval = watch.chat.pendingApproval?.approval
        check(approval?.kind == .read && approval?.summary.hasSuffix("/note.txt") == true && watch.chat.acpCalls.last?.title.hasSuffix("/note.txt") == true,
              "OpenCode's question about a file outside the project names the file: \(approval?.summary ?? "nothing"), \(watch.chat.acpCalls.last?.title ?? "nothing")")
        await engine.stop()
    }

    /// Where the harness is told of no sight, a picture would be lost: it goes as its path, and the composer says so first.
    private static func filesSight() {
        for harness in ["claude", "codex", "pi"] + AcpHarness.harnesses.sorted() {
            let conversation = ChatSessionController(harness: harness, folder: "/p", model: "mystery") { _ in FakeChatEngine(harness: harness) }
            conversation.vision = .unknown
            let told = harness == "claude", name = Harness.named(harness).name
            check(told ? conversation.sight == .unknown && conversation.blindness == nil
                  : conversation.sight == .blind && conversation.blindness == (harness == "goose" ? ChatAttachmentWords.unlisted(name) : harness == "hermes" ? ChatAttachmentWords.elsewhere(name) : ChatAttachmentWords.withheld(name)),
                  "\(harness) with a model nothing says of: \(conversation.blindness ?? "the picture goes")")
            conversation.vision = .sees
            check((conversation.sight == .sees) == (harness != "goose") && (conversation.blindness == nil) == (harness != "goose"),
                  "\(harness) with one that sees: \(conversation.blindness ?? "the picture goes")")
            conversation.vision = .blind
            check(conversation.sight == .blind && conversation.blindness == ChatAttachmentWords.blind("mystery"), "\(harness) with one that doesn't: \(conversation.blindness ?? "nothing")")
        }
    }
}
