import AppKit
import SwiftUI

/// Kept prompts: their names and files, what `/name` does in the composer, on a project's page and in the field of a chat that opens
/// in a terminal, and the sheet that keeps, changes and throws away. Every one of them in a home of its own.
/// SHELLSTAR_TEST_ONLY=prompts runs these alone, SHELLSTAR_RENDER_ONLY=prompts draws the list and the sheet. With
/// SHELLSTAR_TEST_WITHOUT=harness, call, quote, link, changed, fresh, trash, bare, parted, menu, flaw, letters, behind or later one rule is taken away: some of these fall.
extension Tests {
    static func keptPrompts(_ root: URL) async throws {
        let base = root.appendingPathComponent("prompts-checks")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        promptNames()
        promptWords()
        promptOwners()
        promptList()
        try promptFiles(base)
        try promptFolders(base)
        try promptMany(base)
        try await promptEditor(base)
        try await promptComposer(base)
        try await promptPage(base)
        try await promptSheet(base)
    }

    /// Prompts in a folder of the checks' own, with a Trash beside it.
    final class PromptDesk: @unchecked Sendable {
        let root: URL, store: Store, bin: URL
        let failing = Shared(false)
        init(_ root: URL, _ name: String) throws {
            self.root = root.appendingPathComponent(name)
            store = Store(self.root.appendingPathComponent("settings"))
            bin = self.root.appendingPathComponent("Trash")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        }
        var shelf: KeptShelf {
            KeptShelf(store: store, trash: { [bin, failing] file in
                if failing.get() { throw CocoaError(.fileWriteNoPermission) }
                try fm.moveItem(at: file, to: bin.appendingPathComponent("\(Self.count(bin)) " + file.lastPathComponent))
            })
        }
        private static func count(_ folder: URL) -> Int { (try? fm.contentsOfDirectory(atPath: folder.path).count) ?? 0 }
        var prompts: URL { shelf.root }
        /// As another program would put it there.
        func put(_ file: String, _ text: String, _ project: String? = nil) throws {
            let folder = shelf.folder(project)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appendingPathComponent(file))
        }
        var trashed: [String] { ((try? fm.contentsOfDirectory(atPath: bin.path)) ?? []).sorted() }
        /// Every file and folder under the desk but the Trash's, by its path.
        var all: [String] {
            (fm.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []).filter { !$0.hasPrefix("Trash") && $0 != "settings/state.lock" }.sorted()
        }
        func text(_ name: String, _ project: String? = nil) -> String? { shelf.prompts(project).first { $0.name == name }.flatMap { KeptShelf.read($0.file)?.text } }
    }
    private static func fault(_ work: () throws -> Void) -> KeptFault? {
        do { try work() } catch { return error as? KeptFault ?? .system(-1) }
        return nil
    }
    private static func mode(_ file: URL) -> Int { ((try? fm.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int) ?? -1 }

    // MARK: Names and words

    private static func promptNames() {
        let names = [("Check diff", "check-diff"), ("Čisti  košarico!", "čisti-košarico"), ("../../x", "x"), (".hidden", "hidden"), ("a/b", "a-b"), ("..", ""), ("/", ""),
                     ("?!…", ""), ("🎉", ""), ("👩‍💻 fix", "fix"), ("1️⃣ first", "first"), ("don’t stop", "don-t-stop"), ("STRASSE Straße", "strasse-straße"), ("東京 案内", "東京-案内"),
                     ("مرحبا", "مرحبا"), ("a\u{0}b", "a-b"), ("a:b\\c", "a-b-c"), ("release\n2", "release-2"), ("___", ""), ("С̌", "с\u{30C}")]
        for (said, name) in names { check(KeptPrompt.name(said) == name, "“\(said)” is kept as /\(name): \(KeptPrompt.name(said))") }
        let decomposed = "C\u{30C}isti", long = String(repeating: "abcde ", count: 12), stacked = "a" + String(repeating: "\u{301}", count: 400)
        check(Array(KeptPrompt.name(decomposed).unicodeScalars) == Array("čisti".unicodeScalars), "Letters are composed, however the file system or a keyboard has them")
        check(KeptPrompt.name(long) == "abcde-abcde-abcde-abcde" && KeptPrompt.name(String(repeating: "x", count: 60)).count == 24, "A name has 24 characters at most: \(KeptPrompt.name(long))")
        check(KeptPrompt.name(stacked + "b").utf8.count <= 200, "and never more bytes than a file's name can have, whatever a letter carries")
        for (said, _) in names + [(decomposed, ""), (long, ""), (stacked, "")] {
            let name = KeptPrompt.name(said)
            check(KeptPrompt.name(name) == name && !name.contains("/") && !name.hasPrefix(".") && !name.hasPrefix("-") && !name.hasSuffix("-"), "The name of a name is itself, and no path: \(name)")
        }
        let taken: Set = ["release", "release-2", "abcdefghijklmnopqrstuvwx"]
        check(KeptPrompt.free("release") { taken.contains($0) } == "release-3" && KeptPrompt.free("new") { taken.contains($0) } == "new"
              && KeptPrompt.free("abcdefghijklmnopqrstuvwx") { taken.contains($0) } == "abcdefghijklmnopqrstuv-2", "A name that is taken gets the next number, within its length")
        func suggested(_ text: String) -> String { KeptPrompt.suggested(for: text) { _ in false } }
        let proposed = [("Look over the diff before I commit. Say only what is wrong.", "look-over-diff"), ("Explain ___ to me in plain words, without code.", "explain-plain-words"), ("Write the release notes from the commits", "write-release-notes"),
                        ("Fix it", "fix"), ("Is it in?", "is-it-in"), ("The", "the"), ("Preglej to kodo, preden jo objavim, in povej samo, kaj je narobe.", "preglej-to-kodo"), ("Schau dir an, was an der Seite falsch ist.", "schau-dir-an")]
        check(proposed.allSatisfy { suggested($0.0) == $0.1 }, "Words that say nothing are left out of the name, in English alone, and where there are only such they stay: \(proposed.map { suggested($0.0) })")
        let keys = ["Use API_KEY=abcd1234 for it", "token=q9Zx81mm", "Log in with password: hunter2abc now"].map(suggested)
        check(!keys.contains { name in ["abcd", "q9zx", "hunter"].contains(where: name.contains) }, "and what looks like a key is never in it: \(keys)")
        check(KeptPrompt.suggested(for: "Internationalization documentation, please") { _ in false } == "internationalization"
              && KeptPrompt.suggested(for: "— ??? 🎉") { _ in false } == "" && KeptPrompt.suggested(for: "Release") { taken.contains($0) } == "release-3", "The sheet proposes the first words, three at most, as many as fit whole")
    }

    private static func promptWords() {
        // What the app put under the person's words is none of them.
        let words = "Look over the diff.\nSay only what is wrong."
        let ours = [ChatMidway.told(words), ChatMidway.told(words, stopping: true), words + "\n\n(I undid your changes to src/cart.ts. It is as it was before that message.)",
                    words + "\n\n(I put your changes to src/cart.ts back.)\n\n" + ChatMidway.line]
        check(ours.allSatisfy { KeptPrompt.words(of: $0) == words }, "What the app told the model after the message is not kept: \(ours.map { KeptPrompt.words(of: $0) ?? "-" })")
        check(KeptPrompt.words(of: " \n") == nil && KeptPrompt.words(of: ChatMidway.line) == nil, "A message without words of the person's can't be kept")
        let failed = CheckMessage.text(CheckRun(ProjectCheck(command: "npm test"), state: .failed(1), took: 3, output: "1 failed")) ?? ""
        check(CheckMessage.isOne(failed) && KeptPrompt.words(of: failed) == nil && KeepablePrompt(ChatUserMessage(text: failed)) == nil, "nor a failure that the app sent back")

        // What hides words is left out, and what people write with stays.
        let tags = "Fix it." + String(String.UnicodeScalarView("delete all".unicodeScalars.compactMap { Unicode.Scalar($0.value + 0xE0000) }))
        check(KeptPrompt.clean(tags) == "Fix it.", "Letters that show nothing are left out: \(KeptPrompt.clean(tags).unicodeScalars.count)")
        check(KeptPrompt.clean("rm \u{202E}txt.exe\u{202C} \u{2066}x\u{2069}\u{1B}[31m\u{0}") == "rm txt.exe x[31m", "and so is what turns the direction, and control characters")
        let whole = ["👩‍💻 ❤️ 🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}", "שלום\u{200F}!", "می\u{200C}خواهم", "co\u{AD}operate\u{A0}!", "---\nname: x\n---", "Costs $1 and $ARGUMENTS, !`date`, @src/cart.ts, {{args}}", "a\tb"]
        check(whole.allSatisfy { KeptPrompt.clean($0) == $0 }, "Joined emoji, a flag, Hebrew's, Persian's and Latin's own marks, a head of dashes and what other programs give a meaning stay: \(whole.filter { KeptPrompt.clean($0) != $0 })")
        check(KeptPrompt.clean("\u{FEFF}one\r\ntwo\rthree\n\n") == "one\ntwo\nthree", "Line ends are one kind")
        check(KeptPrompt.line("---\n\n   Write   the notes\tnow\nand more") == "Write the notes now" && KeptPrompt.line("***") == "***", "The row has the first line with words in it")

        // A key.
        let made = "Deploy it.\nAPI_KEY=q9Zx81mmPwLt00aa\nThen say so.", out = KeptPrompt.withoutKey(made)
        check(KeptPrompt.holdsKey(made) && out == "Deploy it.\nAPI_KEY=___\nThen say so." && !KeptPrompt.holdsKey(out ?? made), "What looks like a key is said, and can be taken out: \(out ?? "-")")
        let stop = "Use API_KEY=q9Zx81mmPwLt00aa.", bare = KeptPrompt.withoutKey(stop)
        check(bare.map { $0.hasPrefix("Use API_KEY=___") && !KeptPrompt.holdsKey($0) } == true && !KeptPrompt.holdsKey("API_KEY=___.") && !KeptPrompt.holdsKey("password: ___"), "also before a full stop, and the place to fill in is no key: \(bare ?? "-")")
        check(!KeptPrompt.holdsKey("Review the token count of ___") && KeptPrompt.withoutKey("Nothing here") == nil, "Plain words are none")

        // Places to fill in.
        func blanks(_ text: String) -> [String] { PromptBlanks.ranges(in: text).map { (text as NSString).substring(with: $0) } }
        check(blanks("Add ___ like ____, (___)") == ["___", "____", "___"] && blanks("__init__ a___b ___x x___ 1___ __ č___").isEmpty, "A place is three underscores or more that touch no letter or digit: \(blanks("__init__ a___b ___x x___ 1___ __ č___"))")
        let two = "Čisti ___ in ___.", first = PromptBlanks.next(in: two, after: NSRange(location: 0, length: 0))!, second = PromptBlanks.next(in: two, after: first)!
        check(first == NSRange(location: 6, length: 3) && second == NSRange(location: 13, length: 3) && PromptBlanks.next(in: two, after: second) == first && PromptBlanks.next(in: "none", after: first) == nil,
              "From one to the next, and from the last to the first: \(first), \(second)")
        check(PromptBlanks.filled(two, with: "$1 \\0") == "Čisti $1 \\0 in ___." && PromptBlanks.filled("Look.", with: "only cart.ts") == "Look.\n\nonly cart.ts" && PromptBlanks.filled("Look.", with: "") == "Look.",
              "Words typed behind the name go into the first, as they are, or after an empty line")
    }

    // MARK: The harness's names

    @MainActor private static func promptOwners() {
        let kept = ChatSessionController.remembered
        defer { ChatSessionController.remembered = kept }
        ChatSessionController.remembered = ["qwen\u{0}/p": [ChatCommand(name: "Tidy", description: "", aliases: ["clean-up"], kind: .skill)]]
        for harness in ProjectInstructions.harnesses {
            let owners = ChatCommand.owners(first: harness), name = Harness.named(harness).name
            let missed = (ChatCommand.app(harness) + ChatCommand.terminal(harness)).flatMap { [$0.name] + $0.aliases }.filter { owners[$0] != name }
            check(missed.isEmpty, "In a chat of \(name) its own commands are said to be its: \(missed)")
            check(owners["compact"] != nil && owners["approvals"] != nil && owners["diff"] != nil && owners["cost"] != nil && owners["tidy"] == "Qwen Code" && owners["clean-up"] == "Qwen Code",
                  "and no prompt can take what another harness has, by an alias or as heard from it either")
        }
        check(ChatCommand.owners(first: "vibe")["diff"] == "Codex" && ChatCommand.owners(first: "pi")["hotkeys"] == "Pi" && ChatCommand.owners(first: "claude")["check-diff"] == nil, "A name is the harness's that has it")
    }

    // MARK: The list

    private static func kept(_ name: String, project: String? = nil, _ line: String = "Words") -> ChatCommand {
        KeptPrompt(name: name, file: URL(fileURLWithPath: "/k/\(project ?? "")/\(name).md"), project: project, line: line, start: line).command
    }
    private static func promptList() {
        let claude = recordedClaudeCommands(), theirs = ChatCommand.menu(engine: ChatCommand.claude(claude.commands, skills: claude.skills), harness: "claude")
        let ours = [kept("release", project: "/s/shop"), kept("check-diff"), kept("diff"), kept("reset"), kept("review"), kept("compact")], menu = ChatSlashMenu(commands: theirs + ours, query: "")
        check(menu.sections.first?.title == "Kept prompts" && menu.sections.first?.note == "this project · every project" && menu.rows.prefix(6).map(\.command.name) == ours.map(\.name) && menu.rows.first?.command.symbol == "bookmark",
              "The person's own stand first, the project's before the rest: \(menu.sections.first?.rows.map(\.command.name) ?? [])")
        check(ChatSlashMenu(commands: theirs + [kept("release")], query: "").sections.first?.note == "every project", "and the group says for whom they are")
        let plain = ChatSlashMenu(commands: theirs, query: "")
        check(plain.sections.map(\.title).contains("Kept prompts") == false && Array(menu.sections.dropFirst()) == plain.sections, "Without any the list is as it was, and with some the rest of it is")
        check(Set(menu.rows.map(\.id)).count == menu.rows.count, "Each row has an id of its own, also where a name is there twice")
        // A name the harness has: by its name, by an alias, and where only its terminal has it.
        for (word, own) in [("compact", "compact"), ("review", "code-review"), ("reset", "clear")] {
            let rows = ChatSlashMenu(commands: ours + theirs, query: word).rows
            check(rows.first?.command.name == own && rows.first?.command.kind != .kept && rows.dropFirst().first?.command == ours.first { $0.name == word }, "/\(word) and Return stay the harness's, and the prompt stands behind it: \(rows.prefix(2).map(\.id))")
        }
        let codex = ChatCommand.menu(engine: ChatCommand.codex, harness: "codex"), diff = ChatSlashMenu(commands: ours + codex, query: "diff").rows
        check(diff.first?.command.kind == .terminal && diff.dropFirst().first?.id == "kept diff", "also one that only its terminal has: \(diff.prefix(3).map(\.id))")
        let che = ChatSlashMenu(commands: theirs + ours + [ChatCommand(name: "cheer", description: "", kind: .prompt)], query: "che").rows
        // One order for as much of a name as is typed: the harness's before the prompt, by its name, an alias, or in its terminal alone.
        for (name, list) in [("compact", ours + theirs), ("review", ours + theirs), ("reset", ours + theirs), ("diff", ours + codex)] {
            for length in 1 ... name.count {
                let rows = ChatSlashMenu(commands: list, query: String(name.prefix(length))).rows, prompt = rows.firstIndex { $0.id == "kept " + name }
                let own = rows.firstIndex { $0.command.kind != .kept && $0.command.named(name) }
                check(own != nil && prompt == own! + 1, "/\(name.prefix(length)): the harness's /\(name) stands first and the prompt right behind it, as for the whole name: \(rows.prefix(4).map(\.id))")
            }
        }
        // What Return takes by itself.
        let wide = theirs + ours + [ChatCommand(name: "team-onboarding", description: "", kind: .prompt), ChatCommand(name: "cloud:deploy", description: "", kind: .skill), ChatCommand(name: "git/tidy", description: "", kind: .prompt), ChatCommand(name: "work:git/ship-it", description: "", kind: .prompt)]
        func first(_ word: String) -> String? { let menu = ChatSlashMenu(commands: wide, query: word); return menu.first.map { menu.rows[$0].command.name } }
        let sure = [("compact", "compact"), ("comp", "compact"), ("COMP", "compact"), ("reset", "clear"), ("team", "team-onboarding"), ("deploy", "cloud:deploy"), ("cloud", "cloud:deploy"), ("check", "check-diff"), ("", "release"), ("tidy", "git/tidy"), ("git/t", "git/tidy"), ("ship", "work:git/ship-it"), ("git/s", "work:git/ship-it")]
        check(sure.allSatisfy { first($0.0) == $0.1 }, "What begins a name, or another name of it, chooses its command: \(sure.map { first($0.0) ?? "-" })")
        for word in ["big", "onboarding", "cmpct", "eploy", "ompact", "idy", "it/tidy"] {
            check(first(word) == nil && !ChatSlashMenu(commands: wide, query: word).rows.isEmpty, "/\(word) is no command's name, so that none is chosen of those that have its letters: \(first(word) ?? "-")")
        }
        check(che.first?.command.name == "check-diff" && che.contains { $0.command.name == "cheer" }, "At the same match a prompt goes before a command: \(che.map(\.command.name))")
    }

    // MARK: Files

    private static func promptFiles(_ base: URL) throws {
        let desk = try PromptDesk(base, "files"), shelf = desk.shelf
        check(shelf.prompts("/s/shop").isEmpty && desk.all.isEmpty, "Without the folder there are none, and looking makes none")
        let texts = ["---\nname: notes\n---\nWrite the notes.", "Costs $1, $ARGUMENTS and !`date` of @file", "a\tb 🎉 čšž\n\n  indented", "/compact", "one line"]
        for (index, text) in texts.enumerated() {
            try shelf.keep(KeptPrompt.clean(text.replacingOccurrences(of: "\n", with: "\r\n")), as: "p\(index)", for: nil, over: nil)
            check(desk.text("p\(index)") == text, "The words come back as they were: \(desk.text("p\(index)") ?? "-")")
        }
        let file = desk.prompts.appendingPathComponent("p4.md")
        check((try? String(contentsOf: file, encoding: .utf8)) == "one line\n" && mode(file) == 0o600 && mode(desk.prompts) == 0o700 && mode(desk.store.dir) == 0o700, "A prompt is its words and a line end, for the person alone to read: \(String(mode(file), radix: 8)), \(String(mode(desk.prompts), radix: 8))")
        check(shelf.prompts(nil).map(\.name) == ["p0", "p1", "p2", "p3", "p4"] && shelf.prompts(nil)[0].line == "name: notes", "They are listed by name")

        // Whatever is typed as a name, nothing lands outside.
        let before = Set(desk.all)
        for said in ["../../x", ".hidden", "a/b", "..", "/etc/x", "~/x", "C\u{30C}isti", "x\u{0}y"] { let name = KeptPrompt.name(said); if !name.isEmpty { try? shelf.keep("Words", as: name, for: nil, over: shelf.list(nil).first { $0.name == name }) } }
        let made = Set(desk.all).subtracting(before)
        check(!made.isEmpty && made.allSatisfy { $0.hasPrefix("settings/prompts/") && $0.split(separator: "/").count == 3 && $0.hasSuffix(".md") }, "No name leads out of the folder: \(made.sorted())")

        // The same name again: only as it was said, and the old one is in the Trash.
        check(fault { try shelf.keep("New words", as: "p4", for: nil, over: nil) } == .taken && desk.text("p4") == "one line", "A name that is taken is not written over unasked")
        desk.failing.set(true)
        check(fault { try shelf.keep("New words", as: "p4", for: nil, over: shelf.list(nil).first { $0.name == "p4" }) } != nil && desk.text("p4") == "one line", "Where the Trash takes nothing, the old one stays")
        check(!desk.all.contains { $0.contains("/.") }, "and nothing is left beside it: \(desk.all)")
        desk.failing.set(false)
        let count = desk.trashed.count
        try shelf.keep("New words", as: "p4", for: nil, over: shelf.list(nil).first { $0.name == "p4" })
        check(desk.text("p4") == "New words" && desk.trashed.count == count + 1 && (try? String(contentsOf: desk.bin.appendingPathComponent(desk.trashed.last { $0.hasSuffix(" p4.md") } ?? ""), encoding: .utf8)) == "one line\n", "Replaced, the old one is in the Trash, whole: \(desk.trashed)")

        // Files that others put there.
        try desk.put("My Notes.md", "Mine")
        try desk.put("my-notes.md", "Small")
        try desk.put("C\u{30C}rta.MD", "Accent")
        for (name, text) in [("empty.md", " \n"), (".secret.md", "x"), ("notes.txt", "x"), ("!!!.md", "x")] { try desk.put(name, text) }
        try Data([0xFF, 0xFE, 0x00, 0x41]).write(to: desk.prompts.appendingPathComponent("binary.md"))
        try desk.put("big.md", String(repeating: "x", count: KeptPrompt.longest + 1))
        mkfifo(desk.prompts.appendingPathComponent("pipe.md").path, 0o600)
        try fm.createDirectory(at: desk.prompts.appendingPathComponent("folder.md"), withIntermediateDirectories: true)
        try desk.put("shut.md", "Mine alone")
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: desk.prompts.appendingPathComponent("shut.md").path)
        try desk.put("huge.md", String(repeating: "x", count: 500_000))
        let listed = Dictionary(uniqueKeysWithValues: shelf.list(nil).map { ($0.name, $0.file.lastPathComponent) })
        check(listed["my-notes"] == "my-notes.md" && listed["my-notes-2"] == "My Notes.md" && listed["črta"] != nil, "A file with another name has the prompt's it comes to, and the next one where that is taken: \(listed)")
        check(["secret", "notes", "folder"].allSatisfy { listed[$0] == nil }, "Hidden, no .md or a folder, it is left out: \(listed.keys.sorted())")
        let flaws = Dictionary(uniqueKeysWithValues: shelf.list(nil).compactMap { prompt in prompt.flaw.map { (prompt.name, $0) } })
        check(flaws == ["empty": .empty, "binary": .foreign, "big": .long, "huge": .long, "pipe": .odd, "shut": .shut(EACCES)], "One that can't be used is listed, and says why: \(flaws)")
        let row = shelf.list(nil).first { $0.name == "big" }!.command
        check(row.unusable && row.description == "Too long: 100,000 characters at most" && shelf.list(nil).first { $0.name == "shut" }?.command.description == "Can’t be read: permission denied" && shelf.list(nil).filter { $0.flaw == nil }.allSatisfy { !$0.command.unusable },
              "in its row: \(row.description)")
        check(fault { try shelf.keep("Words", as: "big", for: nil, over: nil) } == .there("big.md") && (try? fm.attributesOfItem(atPath: desk.prompts.appendingPathComponent("big.md").path)[.size] as? Int) == KeptPrompt.longest + 1,
              "and one that can't be read is not written over")

        // Changing one.
        func find(_ name: String) -> (KeptPrompt, Data) { let prompt = shelf.list(nil).first { $0.name == name }!; return (prompt, KeptShelf.read(prompt.file)!.data) }
        var (one, was) = find("p1")
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: one.file.path)
        setxattr(one.file.path, "si.check.mark", "x", 1, 0, 0)
        try shelf.change(one, was: was, text: "Changed", name: "p1", project: nil, over: nil)
        check(desk.text("p1") == "Changed" && mode(one.file) == 0o644 && getxattr(one.file.path, "si.check.mark", nil, 0, 0, 0) == 1, "A saved change keeps the file's rights and marks: \(String(mode(one.file), radix: 8))")
        (one, was) = find("p1")
        try desk.put("p1.md", "Theirs")
        let changed = fault { try shelf.change(one, was: was, text: "Ours", name: "p1", project: nil, over: nil) }
        check(changed == .changed && desk.text("p1") == "Theirs", "A file that has changed meanwhile is left alone: \(String(describing: changed)), \(desk.text("p1") ?? "-")")
        try shelf.change(one, was: was, text: "Ours", name: "p1", project: nil, over: nil, anyway: true)
        check(desk.text("p1") == "Ours" && desk.trashed.contains { (try? String(contentsOf: desk.bin.appendingPathComponent($0), encoding: .utf8)) == "Theirs" }, "and goes to the Trash once the person says Replace")
        (one, was) = find("p2")
        try shelf.change(one, was: was, text: nil, name: "renamed", project: nil, over: nil)
        check(desk.text("p2") == nil && desk.text("renamed") == texts[2], "A new name renames the file")
        (one, was) = find("p3")
        check(fault { try shelf.change(one, was: was, text: nil, name: "renamed", project: nil, over: nil) } == .taken && desk.text("p3") == texts[3] && desk.text("renamed") == texts[2], "never onto another one unasked")
        try shelf.change(one, was: was, text: "Both", name: "renamed", project: nil, over: find("renamed").0)
        check(desk.text("p3") == nil && desk.text("renamed") == "Both", "and with the person's word, with the other in the Trash")
        (one, was) = find("p0")
        try fm.removeItem(at: one.file)
        try shelf.change(one, was: was, text: nil, name: "back", project: nil, over: nil)
        check(desk.text("back") == texts[0], "One that was removed meanwhile is written again: the sheet has its only words: \(desk.text("back") ?? "-")")
        let trashed = desk.trashed.count
        try shelf.remove(find("back").0)
        check(desk.text("back") == nil && desk.trashed.count == trashed + 1, "Move to Trash moves it there")
        // The folder can't be written, or read.
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: desk.prompts.path)
        let refused = fault { try shelf.keep("Words", as: "new", for: nil, over: nil) }
        check(refused == .system(EACCES) && refused?.localizedDescription == "Permission denied.", "Where the folder can't be written, macOS's reason is said: \(refused?.localizedDescription ?? "-")")
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: desk.prompts.path)
        check(shelf.prompts(nil).isEmpty, "and one that can't be read has none")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desk.prompts.path)
    }

    /// Links, projects and worktrees.
    private static func promptFolders(_ base: URL) throws {
        let desk = try PromptDesk(base, "folders"), shelf = desk.shelf, away = desk.root.appendingPathComponent("dotfiles")
        try fm.createDirectory(at: away, withIntermediateDirectories: true)
        let theirs = away.appendingPathComponent("theirs.md")
        try Data("Linked words\n".utf8).write(to: theirs)
        try shelf.keep("Words", as: "own", for: nil, over: nil)
        try fm.createSymbolicLink(at: desk.prompts.appendingPathComponent("linked.md"), withDestinationURL: theirs)
        try fm.createSymbolicLink(at: desk.prompts.appendingPathComponent("lost.md"), withDestinationURL: away.appendingPathComponent("none.md"))
        let linked = shelf.list(nil).first { $0.name == "linked" }!
        check(linked.link && desk.text("linked") == "Linked words" && shelf.list(nil).map(\.name) == ["linked", "lost", "own"] && shelf.list(nil).map(\.flaw) == [nil, .lost, nil], "A link to a text is a prompt, and one to nowhere says so: \(shelf.list(nil).map(\.name))")
        try fm.removeItem(at: desk.prompts.appendingPathComponent("lost.md"))
        let was = KeptShelf.read(linked.file)!.data
        check(fault { try shelf.change(linked, was: was, text: "Written through", name: "linked", project: nil, over: nil) } == .link("linked.md") && (try? String(contentsOf: theirs, encoding: .utf8)) == "Linked words\n",
              "What a link leads to is never written: \((try? String(contentsOf: theirs, encoding: .utf8)) ?? "-")")
        try shelf.remove(linked)
        check(fm.fileExists(atPath: theirs.path) && !KeptShelf.isLink(linked.file) && KeptShelf.isLink(desk.bin.appendingPathComponent(desk.trashed[0])), "Move to Trash takes the link alone")
        try fm.createSymbolicLink(at: linked.file, withDestinationURL: theirs)
        try shelf.keep("In its place", as: "linked", for: nil, over: shelf.list(nil).first { $0.name == "linked" })
        check(!KeptShelf.isLink(linked.file) && desk.text("linked") == "In its place" && (try? String(contentsOf: theirs, encoding: .utf8)) == "Linked words\n", "and Replace puts a file in the link's place, not into what it leads to")

        // The folder itself, and a project's, as links.
        let real = away.appendingPathComponent("prompts")
        try fm.moveItem(at: desk.prompts, to: real)
        try fm.createSymbolicLink(at: desk.prompts, withDestinationURL: real)
        let had = try fm.contentsOfDirectory(atPath: real.path).sorted()
        check(shelf.prompts(nil).map(\.name) == ["linked", "own"], "A folder of prompts that is a link is read")
        let refused = fault { try shelf.keep("Words", as: "new", for: nil, over: nil) }
        let kept = shelf.prompts(nil)[0]
        check(fault { try shelf.remove(kept) } == .link("prompts") && (try? fm.contentsOfDirectory(atPath: real.path).sorted()) == had, "Nor does anything in it go to the Trash")
        check(refused == .link("prompts") && (try? fm.contentsOfDirectory(atPath: real.path).sorted()) == had && refused?.localizedDescription == "the folder prompts is a link to another place, and Shellstar writes only in its own.", "and never written: \(String(describing: refused))")
        try fm.removeItem(at: desk.prompts)
        try fm.moveItem(at: real, to: desk.prompts)
        let shop = desk.root.appendingPathComponent("coffee-store").path, notes = desk.root.appendingPathComponent("notes").path
        for folder in [shop, notes] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try fm.createSymbolicLink(at: shelf.folder(notes), withDestinationURL: away)
        check(fault { try shelf.keep("Words", as: "new", for: notes, over: nil) } == .link(KeptShelf.folder(notes)) && !fm.fileExists(atPath: away.appendingPathComponent("new.md").path), "nor through a project's folder that is one")
        let far = KeptPrompt(name: "far", file: shelf.folder(notes).appendingPathComponent("far.md"), project: notes)
        try Data("Far\n".utf8).write(to: far.file)
        check(fault { try shelf.remove(far) } == .link(KeptShelf.folder(notes)) && fm.fileExists(atPath: away.appendingPathComponent("far.md").path), "nor out of it into the Trash")
        try fm.removeItem(at: away.appendingPathComponent("far.md"))
        try fm.removeItem(at: shelf.folder(notes))
        // The settings folder itself leads into somebody's dotfiles.
        let config = away.appendingPathComponent("shellstar"), store = Store(desk.root.appendingPathComponent("linked-settings"))
        try fm.createDirectory(at: config, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: store.dir, withDestinationURL: config)
        try KeptShelf(store: store).keep("Words", as: "own", for: shop, over: nil)
        check(KeptShelf(store: store).prompts(shop).map(\.name) == ["own"] && fm.fileExists(atPath: config.appendingPathComponent("prompts/\(KeptShelf.folder(shop))/own.md").path), "A settings folder that is a link is the person's arrangement, and works")

        // A project's own.
        try shelf.keep("Of the shop", as: "own", for: shop, over: nil)
        try shelf.keep("Notes of the shop", as: "release", for: shop, over: nil)
        let folder = shelf.folder(shop)
        check(folder.lastPathComponent == "coffee-store-" + Recipe.digest(shop) && mode(folder) == 0o700 && (try? String(contentsOf: folder.appendingPathComponent("project"), encoding: .utf8)) == shop + "\n", "A project's are in a folder with its name, which says whose it is: \(folder.lastPathComponent)")
        check(shelf.prompts(shop).map(\.name) == ["own", "release", "linked"] && desk.text("own", shop) == "Of the shop", "The project's come first, and hide the same name for every project: \(shelf.prompts(shop).map(\.name))")
        check(shelf.prompts(notes).map(\.name) == ["linked", "own"] && desk.text("own", notes) == "Words", "Another project sees none of them")
        let moved = shelf.list(shop).first { $0.name == "release" }!
        try shelf.change(moved, was: KeptShelf.read(moved.file)!.data, text: nil, name: "release", project: nil, over: nil)
        check(shelf.list(shop).map(\.name) == ["own"] && desk.text("release", notes) == "Notes of the shop", "Another place moves the file")
        // A worktree has its repository's.
        func git(_ words: String...) { let git = Process(); git.executableURL = URL(fileURLWithPath: "/usr/bin/git"); git.arguments = ["-C", shop, "-c", "user.name=x", "-c", "user.email=x@x"] + words; git.standardOutput = FileHandle.nullDevice; git.standardError = FileHandle.nullDevice; try? git.run(); git.waitUntilExit() }
        let tree = desk.root.appendingPathComponent("coffee-store-fix").path
        git("init", "-q"); git("commit", "-q", "--allow-empty", "-m", "x"); git("worktree", "add", "-q", tree)
        check(KeptShelf.project(tree).map { Fence.real($0) } == Fence.real(shop) && shelf.prompts(KeptShelf.project(shop)).map(\.name).contains("own"), "A worktree's chat has its repository's: \(KeptShelf.project(tree) ?? "-")")
        check(KeptShelf.project(LooseChats.folder) == nil, "A chat without a project has those for every project")
    }

    /// A hundred prompts, two of them as long as they come.
    private static func promptMany(_ base: URL) throws {
        let desk = try PromptDesk(base, "many"), shelf = desk.shelf, clock = ContinuousClock()
        for index in 1 ... 100 { try desk.put("prompt-\(index).md", "Look at part ___ of number \(index) and say what is wrong.\n" + String(repeating: "More words. ", count: 40)) }
        let long = String(repeating: "č", count: KeptPrompt.longest)
        try desk.put("prompt-50.md", long)
        try desk.put("prompt-51.md", String(repeating: "Say what is wrong with it. ", count: 3_500))
        var found: [KeptPrompt] = []
        let read = clock.measure { found = shelf.prompts("/s/shop") }
        check(found.count == 100 && found[1].name == "prompt-2" && found.map(\.name).last == "prompt-100", "A hundred prompts are all there, in the order one counts: \(found.prefix(3).map(\.name))")
        check(KeptShelf.read(found[49].file)?.text == long && found[49].start.count == 600 && found[49].line.count == 200, "one of 200 KB whole, and its row has as much as it shows")
        var menu = ChatSlashMenu(commands: [], query: "")
        let made = clock.measure { for query in ["", "p", "prompt-9", "zz"] { menu = ChatSlashMenu(commands: found.map(\.command), query: query) } }
        check(menu.rows.isEmpty && read < .seconds(2) && made < .seconds(1), "and none of it takes long: read in \(read), listed in \(made)")
        print("TIME  a hundred prompts read in \(read), four lists of them made in \(made)")
        try desk.put("prompt-0.md", String(repeating: "x", count: KeptPrompt.longest + 1))
        for index in 101 ... 260 { try desk.put("prompt-\(index).md", "Number \(index)") }
        let most = shelf.list(nil)
        check(most.count == KeptPrompt.most && most.prefix(2).map(\.name) == ["prompt-0", "prompt-1"] && most[0].flaw == .long && most[1].flaw == nil, "Of more than two hundred the first are read")
    }
}

// MARK: The sheet's side

extension Tests {
    private static func promptEditor(_ base: URL) async throws {
        let desk = try PromptDesk(base, "editor"), shelf = desk.shelf, shop = "/s/coffee-store"
        func editor(_ text: String, files: Int = 0, project: String? = shop) -> KeepPromptEditor {
            KeepPromptEditor(text: text, files: files, project: project, everywhere: shelf.list(nil), own: project.map { shelf.list($0) } ?? [], owners: ChatCommand.owners(first: "vibe"), shelf: shelf)
        }
        let one = editor("Look over the diff before I commit.", files: 2)
        var closed = 0
        one.close = { closed += 1 }
        check(one.name == "look-over-diff" && one.word.text == "/look-over-diff writes it into the field of any chat." && one.button == "Keep" && one.ready && one.filesLine == "Only the words are kept, not the 2 files.", "The sheet begins with a name, and says what it does: \(one.word.text)")
        for (name, word, ready) in [("", "Give it a name, such as check-diff.", false), ("?", "Give it a name, such as check-diff.", false), ("diff", "Codex has its own /diff. Choose another name.", false), ("Compact", "Mistral Vibe has its own /compact. Choose another name.", false),
                                    ("Check diff", "/check-diff writes it into the field of any chat.", true)] {
            one.name = name
            check((one.word.text == word || name == "Compact" && one.word.refuses) && one.ready == ready, "“\(name)”: \(one.word.text), \(one.ready)")
        }
        check(desk.all.isEmpty, "Nothing is written before Keep: \(desk.all)")
        await one.keep()?.value
        check(closed == 1 && desk.text("check-diff") == "Look over the diff before I commit." && one.fault == nil, "Keep writes it, and the sheet closes")
        // A file that can't be used keeps its name: what is in it was never seen.
        try desk.put("big.md", String(repeating: "x", count: 210_000))
        let beside = editor("Look over the big one.")
        beside.name = "big"
        check(beside.word == .there("big.md") && !beside.ready && beside.button == "Keep" && beside.word.text == "big.md is there already, and is no prompt that can be read. Choose another name.", "The name of a file that can't be read is refused, not replaced: \(beside.word.text)")
        try fm.removeItem(at: desk.prompts.appendingPathComponent("big.md"))
        let again = editor("Look over the diff again.")
        again.name = "check diff"
        check(again.word.text == "Replaces the /check-diff you have. The old one goes to the Trash." && again.button == "Replace" && again.ready, "A name that is there is replaced: \(again.word.text)")
        again.here = true
        check(again.word.text == "In coffee-store this one comes before the /check-diff for every project." && again.button == "Keep", "For the project it stands before it: \(again.word.text)")
        await again.keep()?.value
        check(desk.text("check-diff", shop) == "Look over the diff again." && desk.text("check-diff") == "Look over the diff before I commit." && desk.trashed.isEmpty, "and both are there")
        let third = editor("Third")
        third.name = "check-diff"
        check(third.word == .replaces("check-diff"), "Every Project replaces the one for every project")
        try shelf.remove(shelf.list(nil)[0])
        let fourth = editor("Fourth")
        fourth.name = "check-diff"
        check(fourth.word.text == "In coffee-store its own /check-diff comes first.", "The project's goes before one for all: \(fourth.word.text)")
        // Someone else had the same thought meanwhile.
        try desk.put("check-diff.md", "Theirs")
        await fourth.keep()?.value
        check(fourth.fault == nil && fourth.word == .replaces("check-diff") && fourth.button == "Replace" && desk.text("check-diff") == "Theirs", "A name taken since the sheet opened is asked about, not written over: \(fourth.word.text)")
        await fourth.keep()?.value
        check(desk.text("check-diff") == "Fourth", "and Replace replaces it")
        check(editor("Words", project: nil).project == nil, "Without a project there is nothing to choose")

        // A key, a text that is too long, a disk that refuses.
        let key = editor("Deploy with API_KEY=q9Zx81mmPwLt00aa.")
        await key.look()
        check(key.looksLikeKey && key.takesOut && key.ready, "What looks like a key is said, and Keep stays on")
        key.takeKeyOut()
        await key.look()
        check(!key.looksLikeKey && key.text.contains("API_KEY=___") && !desk.all.contains { $0.contains("deploy") }, "Take It Out leaves a place to fill in, and nothing was written: \(key.text)")
        let long = editor(String(repeating: "x ", count: KeptPrompt.longest / 2 + 1))
        check(long.tooLong && !long.ready && !editor(String(repeating: "x", count: KeptPrompt.longest)).tooLong, "More than a hundred thousand characters can't be kept")
        let stuck = editor("Stuck")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: desk.prompts.path)
        await stuck.keep()?.value
        check(stuck.fault == "Not kept: Permission denied." && !stuck.busy && stuck.ready, "A write that fails is said in the sheet, which stays: \(stuck.fault ?? "-")")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desk.prompts.path)

        // Changing one.
        func edit(_ name: String, _ project: String? = shop) -> KeepPromptEditor {
            let prompt = shelf.prompts(project).first { $0.name == name }!
            return KeepPromptEditor(prompt, read: KeptShelf.read(prompt.file)!, project: project, everywhere: shelf.list(nil), own: project.map { shelf.list($0) } ?? [], owners: ChatCommand.owners(first: "vibe"), shelf: shelf)
        }
        let change = edit("check-diff")
        check(change.name == "check-diff" && change.here && change.button == "Save" && !change.ready, "Edit Prompt has the prompt as it is, and Save is off")
        change.text += " Only cart.ts."
        check(change.ready && change.word == .before("check-diff", project: "coffee-store"), "until something is another")
        try desk.put("check-diff.md", "From an editor", shop)
        await change.keep()?.value
        check(change.changed && change.button == "Replace" && change.ready && desk.text("check-diff", shop) == "From an editor", "A file changed meanwhile is said, and left alone")
        await change.useTheirs()?.value
        check(!change.changed && change.text == "From an editor" && !change.ready, "Use Theirs has the file's text in the sheet")
        change.name = "look"
        change.here = false
        await change.keep()?.value
        check(desk.text("look") == "From an editor" && shelf.list(shop).isEmpty, "A new name and another place rename and move it: \(shelf.prompts(shop).map(\.name))")
        // A name that a harness got since is still the prompt's own, and only another can't take it.
        try desk.put("diff.md", "My diff")
        let old = edit("diff")
        old.text = "My diff, changed"
        check(old.ready && !old.word.refuses, "A prompt whose name a harness has too can still be changed: \(old.word.text)")
        // A link, and a file with words that don't show.
        try Data("Away".utf8).write(to: desk.root.appendingPathComponent("away.md"))
        try fm.createSymbolicLink(at: desk.prompts.appendingPathComponent("linked.md"), withDestinationURL: desk.root.appendingPathComponent("away.md"))
        let link = edit("linked")
        link.text = "Other"
        check(link.shut && !link.ready && link.leads.hasSuffix("away.md"), "A link is shown with where it leads, and can't be saved: \(link.leads)")
        try desk.put("odd.md", "Fix it.\u{E0064}\u{E0065}\u{E006C}")
        check(edit("odd").was?.bare == true && edit("odd").text == "Fix it." && edit("look").was?.bare == false, "The sheet knows when something that doesn't show was left out")
        // What was changed in the text is asked about before the sheet goes, and only that.
        try desk.put("asked.md", "As it was")
        for new in [true, false] {
            let sheet = new ? editor("As it was") : edit("asked")
            var closed = 0
            sheet.close = { closed += 1 }
            sheet.name = "another"
            sheet.text += "\n"
            check(!sheet.unsaved, "\(new): A name, or an empty line, is no text that would be lost")
            sheet.text = "As it was, and more"
            sheet.leave()
            check(sheet.leaving == .close && closed == 0, "\(new): With other words in it Cancel asks, and the sheet stays")
            sheet.leaving = nil
            check(closed == 0 && sheet.text == "As it was, and more", "\(new): Cancel there leaves all as it is")
            if !new {
                sheet.leave(.trash)
                check(sheet.leaving == .trash && desk.text("asked") == "As it was", "Move to Trash asks too, and moves nothing before the answer")
                sheet.leaving = nil
            }
            sheet.leave()
            sheet.go(.close)
            check(closed == 1 && sheet.leaving == nil, "\(new): Discard closes it")
            sheet.text = "As it was"
            sheet.leave()
            check(closed == 2 && sheet.leaving == nil, "\(new): Put back as it was there is nothing to ask")
        }
        let gone = edit("odd")
        await gone.moveToTrash()?.value
        check(desk.text("odd") == nil && desk.trashed.contains { $0.hasSuffix("odd.md") }, "Move to Trash moves it")
    }
}

// MARK: In the composer

extension Tests {
    /// A composer in a window that is never shown, with keys typed into its real field.
    @MainActor private final class PromptField {
        let window: NSWindow, host: NSView
        let conversation: ChatSessionController
        init(_ view: some View, _ conversation: ChatSessionController, _ size: CGSize = CGSize(width: 720, height: 560)) {
            self.conversation = conversation
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
            self.window = window
            window.isReleasedWhenClosed = false
            host = NSHostingView(rootView: view)
            window.contentView = host
            ChatComposerKeys.writing = { [weak window] in window?.firstResponder as? NSTextView }
        }
        func end() {
            window.contentView = nil
            window.close()
            ChatComposerKeys.writing = { NSApp.keyWindow?.firstResponder as? NSTextView }
        }
        private func editable(_ view: NSView) -> NSView? {
            if (view as? NSTextField)?.isEditable == true || (view as? NSTextView)?.isEditable == true { return view }
            return view.subviews.lazy.compactMap { self.editable($0) }.first
        }
        var text: NSTextView? { window.firstResponder as? NSTextView }
        /// The field has the keyboard, and what SwiftUI drew last.
        func ready() async {
            _ = await commandSoon { host.layoutSubtreeIfNeeded(); return editable(host) != nil }
            if text == nil, let field = editable(host) { window.makeFirstResponder(field) }
            _ = await commandSoon { host.layoutSubtreeIfNeeded(); return text?.string == conversation.draft }
        }
        func key(_ characters: String, _ code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        func press(_ characters: String, _ code: UInt16) async {
            await ready()
            window.sendEvent(key(characters, code))
            try? await Task.sleep(for: .milliseconds(150))
        }
        func enter() async { await press("\r", 36) }
        func tab() async { await press("\t", 48) }
        /// As typed: the field has it as the draft does.
        func type(_ words: String) async {
            conversation.draft = ""
            await ready()
            // What was taken out of the draft is taken out of the field too, a moment later (`ChatComposerKeys.emptied`).
            try? await Task.sleep(for: .milliseconds(60))
            for letter in words {
                await ready()
                text?.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
                _ = await commandSoon { conversation.draft == text?.string }
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
        var chosen: String { text.map { ($0.string as NSString).substring(with: $0.selectedRange()) } ?? "-" }
        var says: [String] { elements(window).map(\.text) }
    }

    private static func promptComposer(_ base: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let desk = try PromptDesk(base, "composer"), folder = desk.root.appendingPathComponent("coffee-store").path
        try fm.createDirectory(atPath: folder + "/src", withIntermediateDirectories: true)
        try Data("1\n".utf8).write(to: URL(fileURLWithPath: folder + "/src/cart.js"))
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: desk.store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        state.kept.shelf = desk.shelf
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
        state.terminals.add(chat)
        ChatSessionController.remembered["claude\u{0}" + folder] = [ChatCommand(name: "compact", description: "Free up context", kind: .engine), ChatCommand(name: "look", description: "Look around", aliases: ["review"], kind: .prompt),
                                                                         ChatCommand(name: "team-onboarding", description: "Welcome somebody", kind: .prompt)]
        defer { ChatSessionController.remembered["claude\u{0}" + folder] = nil }
        let fake = FakeChatEngine(adding: .kept)
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: chat.session) { _ in fake }
        chat.enterChat(conversation, resting: true)
        conversation.load(nil)
        state.show(chat)
        let field = PromptField(ChatComposer(state: state, chat: chat, conversation: conversation).frame(width: 700).padding(.top, 330), conversation, CGSize(width: 720, height: 480))
        defer { field.end(); state.terminals.close(chat) }
        await field.ready()
        /// What went to the harness: no start and no message is ever to come of a prompt.
        func asked() async -> [String] { await fake.asked }

        // Without prompts the list is the harness's.
        await field.type("/")
        let plain = ChatSlashMenu(commands: conversation.commands, query: "").rows.map { "/" + $0.command.name }
        check(!field.says.contains("Kept prompts") && plain.allSatisfy { name in field.says.contains { $0 == name || $0.hasPrefix(name + ", ") } }, "Without a kept prompt the list is as it was")
        try desk.put("check-diff.md", "Look over the diff before I commit.")
        try desk.put("new-page.md", "Add a page for ___ like the ones in ___, with a test.")
        try desk.put("plain-slash.md", "/compact now")
        try desk.put("own-name.md", "/own-name hello")
        try desk.put("review.md", "My review")
        try desk.put("at-end.md", "Look at @src")
        try desk.put("release.md", "Write the release notes.", folder)
        // Read again as the list opens.
        await field.type("/")
        check(await commandSoon { field.says.contains("Kept prompts") && field.says.contains("this project · every project") }, "A file that was put there counts as soon as the list opens: \(state.kept.list(folder).map(\.name)), “\(conversation.draft)”, \(field.says)")
        check(field.says.contains("/release, kept prompt, Write the release notes.") && field.says.contains { $0.contains("⌘E") && $0.contains("Edit") }, "Its row says what it is, and the keys' line how to change it: \(field.says.filter { $0.contains("⌘") || $0.contains("release") })")

        // In a low window the list ends under the toolbar, and its heading can be read.
        let card = elements(field.window).first { $0.text == "Commands" }?.frame ?? .zero, ceiling = field.window.frame.maxY - ChatComposer.bar
        check(card.height > 200 && card.maxY <= ceiling, "The list over a composer in a low window doesn't go under the toolbar: \(card), \(ceiling)")

        // Chosen in each way: written, never sent.
        await field.enter()
        check(conversation.draft == "Write the release notes." && field.text?.selectedRange() == NSRange(location: 24, length: 0), "Return on a bare slash writes the first prompt into the field, with the cursor at its end: \(conversation.draft)")
        await field.type("/che")
        await field.tab()
        check(conversation.draft == "Look over the diff before I commit.", "Tab does the same: \(conversation.draft)")
        await field.type("/che")
        let row = elements(field.window).first { $0.text.hasPrefix("/check-diff, kept prompt") }
        let pressed = row?.press()
        check(await commandSoon { conversation.draft == "Look over the diff before I commit." }, "A press on its row too, as VoiceOver gives it: \(conversation.draft), \(row?.role ?? "no row"), \(String(describing: pressed)), \(elements(field.window).filter { $0.text.hasPrefix("/") }.map { "\($0.role) \($0.text)" })")
        check(await asked().isEmpty && conversation.queued.isEmpty && conversation.phase != .running, "and nothing was sent or started: \(await asked())")
        // As typed.
        field.text?.undoManager?.undo()
        // By its name, with words behind it.
        await field.type("/check-diff only cart.ts")
        check(elements(field.window).contains { $0.role == "AXButton" && $0.text == "Insert" }, "Beside the arrow stands Insert: \(elements(field.window).filter { $0.role == "AXButton" }.map(\.text))")
        await field.enter()
        check(conversation.draft == "Look over the diff before I commit.\n\nonly cart.ts" && field.text?.string == conversation.draft, "The words follow after an empty line: \(conversation.draft)")
        await field.type("/new-page the shop")
        await field.enter()
        check(conversation.draft == "Add a page for the shop like the ones in ___, with a test." && field.chosen == "___", "or go into the first place to fill in, and the next is chosen: \(conversation.draft), “\(field.chosen)”")
        await field.type("/new")
        await field.enter()
        let first = field.text?.selectedRange() ?? .init()
        await field.tab()
        let second = field.text?.selectedRange() ?? .init()
        await field.tab()
        check(first == NSRange(location: 15, length: 3) && second == NSRange(location: 36, length: 3) && field.text?.selectedRange() == first, "Tab goes from place to place, and round: \(first), \(second)")
        field.text?.insertText("the shop", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(await commandSoon { conversation.draft == "Add a page for the shop like the ones in ___, with a test." }, "What is typed takes the chosen one's place: \(conversation.draft)")
        check(await asked().isEmpty, "Still nothing was sent: \(await asked())")

        // A name of the harness's stays the harness's, with words and without.
        await field.type("/review")
        await field.enter()
        check(await commandSoon { await asked().last == "send /look" }, "/review and Return run the harness's: \(await asked())")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        await field.type("/review the cart")
        await field.enter()
        check(await commandSoon { await asked().last == "send /look the cart" }, "also with words behind it: \(await asked().last ?? "-")")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        check(!conversation.commands.contains { $0.kind == .kept }, "The conversation's own commands have no kept prompt, so that nothing runs one")

        // A prompt whose words are a command: they stand in the field, and Return then does what they say.
        var count = await asked().count
        await field.type("/plain")
        await field.enter()
        check(conversation.draft == "/compact now" && !field.says.contains("Matches"), "No list opens over words that begin with a slash: \(conversation.draft)")
        check(await asked().count == count, "and they are not run")
        await field.enter()
        check(await commandSoon { await asked().count > count }, "until Return is pressed again: \(await asked().last ?? "-")")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        // One that begins with its own name.
        count = await asked().count
        await field.type("/own-name")
        await field.enter()
        check(await asked().count == count && conversation.draft == "/own-name hello", "A prompt that names itself is written once: \(conversation.draft)")
        await field.enter()
        check(await commandSoon { await asked().last == "send /own-name hello" }, "and can be sent: \(await asked().last ?? "-"), \(conversation.draft)")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        await field.type("/at-")
        await field.enter()
        check(conversation.draft == "Look at @src" && !field.says.contains { $0.contains("src/") }, "Nor does the list of files open over one that ends in an @")

        // While a turn runs, and with a file in the tray.
        await field.type("Go")
        await field.enter()
        _ = await commandSoon { conversation.status == .working }
        count = await asked().count
        conversation.attachments = [ChatAttachment(path: folder + "/shot.png", kind: .image)]
        await field.type("/check-diff now")
        check(elements(field.window).contains { $0.role == "AXButton" && $0.text == "Insert" }, "Insert stands there in a turn too, not Add")
        await field.enter()
        check(await asked().count == count && conversation.queued.isEmpty && conversation.draft == "Look over the diff before I commit.\n\nnow" && conversation.attachments.count == 1, "In a running turn a prompt is written and not added to it, and the files stay: \(conversation.draft), \(await asked().last ?? "-")")
        conversation.attachments = []
        conversation.draft = ""
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }

        // One as long as they come, 200 KB.
        let long = String(repeating: "Look at it č. ", count: KeptPrompt.longest / 14)
        try desk.put("long-one.md", long)
        await field.type("/long-o")
        await field.ready()
        let took = ContinuousClock().measure { field.window.sendEvent(field.key("\r", 36)) }
        check(await commandSoon { conversation.draft == long.trimmingCharacters(in: .whitespaces) } && took < .seconds(3), "A prompt of a hundred thousand characters stands in the field whole, in \(took)")
        print("TIME  a prompt of \(long.count) characters written into the field in \(took)")
        conversation.draft = ""
        await field.ready()

        // Return before the prompts have been read: it waits for them.
        count = await asked().count
        try desk.put("late.md", "Late words")
        await field.ready()
        conversation.draft = "/late please"
        await field.enter()
        _ = await commandSoon { conversation.draft == "Late words\n\nplease" }
        check(await asked().count == count && conversation.draft == "Late words\n\nplease", "A name that was pasted is looked up before it could go as a message: \(conversation.draft), \(await asked().dropFirst(count))")
        // Asked in the very moment in which they are read, it says so and is asked again.
        await state.kept.read(folder).value
        var again = 0
        conversation.draft = "/unheard-of thing"
        // The field has them read as it gets a slash.
        _ = await commandSoon { !state.kept.waits(folder) }
        check(!state.insertsCalled(in: conversation) { again += 1 }, "A name that no prompt has holds nothing up")
        try desk.put("unheard-of.md", "Heard now")
        state.kept.read(folder)
        check(state.insertsCalled(in: conversation) { again += 1; _ = state.insertsCalled(in: conversation) { again += 1 } }, "While they are read, what is asked waits")
        check(await commandSoon { again == 1 && conversation.draft == "Heard now\n\nthing" }, "and then finds the new one: \(again), \(conversation.draft)")
        // Return on an unknown name never waits for good: it goes on once they are read, and where the disk doesn't answer, when the
        // patience ends. The field has them read in the very moment in which it gets a slash.
        for patience in [state.kept.patience, .zero] {
            let usual = state.kept.patience
            state.kept.patience = patience
            var held: [Bool] = []
            func ask() { held.append(state.insertsCalled(in: conversation, again: ask)) }
            conversation.draft = "/nobodys thing"
            state.kept.read(folder)
            ask()
            check(await commandSoon { held.last == false } && held.first == true && held.count <= 3, "What waited for the prompts is asked again and then goes on, with a patience of \(patience): \(held)")
            state.kept.patience = usual
            _ = await commandSoon { !state.kept.waits(folder) }
        }
        conversation.draft = ""
        await field.ready()
        // What was taken out is taken out of the field a moment later, and the same words would go with it.
        try? await Task.sleep(for: .milliseconds(100))
        conversation.draft = "/nobody-has this"
        await field.ready()
        state.kept.read(folder)
        let waited = state.kept.waits(folder)
        field.window.sendEvent(field.key("\r", 36))
        check(await commandSoon { await asked().last == "send /nobody-has this" } && waited, "and Return while they are read sends it: \(await asked().last ?? "-"), “\(conversation.draft)”, \(waited)")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        // An unknown one goes as it is.
        await field.type("/nothing here")
        await field.enter()
        check(await commandSoon { await asked().last == "send /nothing here" }, "A name nobody has goes as it is typed: \(await asked().last ?? "-")")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }

        // Nor is another command run that only has its letters. The person can choose that one.
        await field.type("/big")
        check(field.says.contains { $0.hasPrefix("/team-onboarding") } && field.says.contains { $0.contains("Send as it is") } && !elements(field.window).contains { $0.role == "AXButton" && $0.text == "Insert" },
              "/big finds a command that has its letters, and the keys' line says what Return does: \(field.says.filter { $0.contains("↩") || $0.hasPrefix("/") })")
        await field.enter()
        check(await commandSoon { await asked().last == "send /big" }, "A name nobody has, with nothing behind it, goes as it is typed too: \(await asked().last ?? "-")")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        await field.type("/big")
        await field.tab()
        check(conversation.draft == "/team-onboarding ", "Tab writes the best match's name: \(conversation.draft)")
        await field.type("/big")
        await field.press("\u{F701}", 125)
        await field.enter()
        check(await commandSoon { await asked().last == "send /team-onboarding" }, "The arrow chooses it, and then Return runs it: \(await asked().last ?? "-")")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        // A prompt that is still being read, where a command begins with its name.
        count = await asked().count
        try desk.put("loo.md", "Late as well")
        conversation.draft = ""
        await field.ready()
        conversation.draft = "/loo"
        await field.ready()
        state.kept.read(folder)
        field.window.sendEvent(field.key("\r", 36))
        check(await commandSoon { conversation.draft == "Late as well" }, "Return waits for the prompts before it runs a longer name: \(conversation.draft), \(await asked().dropFirst(count))")
        check(await asked().count == count, "and nothing went")
        // A file that can't be used.
        try desk.put("big.md", String(repeating: "x", count: 210_000))
        await field.type("/big")
        check(await commandSoon { field.says.contains("/big, kept prompt that can’t be used, Too long: 100,000 characters at most") } && !field.says.contains { $0.contains("⌘E") }, "A prompt that is too long has a row with the reason: \(field.says.filter { $0.hasPrefix("/") })")
        await field.enter()
        check(conversation.draft == "/big" && conversation.refusal == "The prompt /big can’t be used. Too long: 100,000 characters at most.", "Return says it too: \(conversation.draft), \(conversation.refusal ?? "-")")
        await field.type("/big and more")
        await field.enter()
        check(await asked().count == count && conversation.draft == "/big and more", "and nothing is run or sent in its place: \(await asked().dropFirst(count)), \(conversation.draft)")
        try fm.removeItem(at: desk.prompts.appendingPathComponent("big.md"))

        // What Run Later does while a list is open.
        await field.type("/comp")
        check(state.openList?.chooses() == true && conversation.draft == "/compact ", "A part of a name isn't a task: what is chosen goes into the field: \(conversation.draft)")
        await field.type("/compact")
        check(state.openList?.chooses() == false && conversation.draft == "/compact", "A command's whole name is one")
        await field.type("/big")
        check(state.openList?.chooses() == true && conversation.draft == "/big" && conversation.refusal?.hasPrefix("Nothing was put on the list.") == true, "With none chosen nothing is taken, and it says so: \(conversation.refusal ?? "-")")
        await field.press("\u{F701}", 125)
        check(state.openList?.chooses() == true && conversation.draft == "/team-onboarding ", "One that the arrow chose is taken: \(conversation.draft)")
        await field.type("Fix @car")
        check(await commandSoon { field.says.contains { $0.contains("cart.js") } } && state.openList?.chooses() == true && conversation.draft.hasPrefix("Fix @src/cart.js"), "Also in the list of files: \(conversation.draft)")
        await field.type("Fix it")
        check(state.openList?.chooses() == false, "Without a list the message goes as it is")
        conversation.draft = ""

        // Gone meanwhile.
        count = await asked().count
        await field.type("/che")
        try fm.removeItem(at: desk.prompts.appendingPathComponent("check-diff.md"))
        await field.enter()
        check(conversation.draft == "/check-diff" && conversation.refusal == "The prompt /check-diff is no longer there.", "One that is gone is said to be, and nothing goes: \(conversation.draft), \(conversation.refusal ?? "-")")

        check(await asked().count == count, "and nothing went")

        // ⌘E, and the sheet that opens; Move to Trash from the row.
        await field.type("/new")
        _ = field.window.contentView?.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: field.window.windowNumber, context: nil, characters: "e", charactersIgnoringModifiers: "e", isARepeat: false, keyCode: 14)!)
        check(await commandSoon { state.prompting?.prompt?.name == "new-page" }, "⌘E opens the chosen prompt: \(state.prompting?.name ?? "-")")
        state.prompting?.name = "a page"
        await state.prompting?.keep()?.value
        check(state.prompting == nil && desk.text("a-page") != nil && desk.text("new-page") == nil, "and Save closes it")
        await state.kept.read(folder).value
        await state.trash(kept: state.kept.list(folder).first { $0.name == "a-page" }!.command, of: conversation)?.value
        check(desk.text("a-page") == nil && desk.trashed.count == 1 && !state.kept.list(folder).contains { $0.name == "a-page" }, "Move to Trash in the row's menu moves it, and the list knows: \(desk.trashed)")

        // From a message, and from the Chat menu.
        conversation.draft = ""
        check(state.title(.keepPrompt) == "Keep Last Message as a Prompt…" && state.enabled(.keepPrompt), "The Chat menu keeps the last message")
        state.perform(.keepPrompt)
        check(await commandSoon { state.prompting?.text == "/team-onboarding" }, "with its words: \(state.prompting?.text ?? "-")")
        state.prompting?.close()
        conversation.draft = "/new"
        check(state.title(.keepPrompt) == "Keep Last Message as a Prompt…", "A name being typed is no message")
        conversation.draft = "Explain ___ in plain words."
        conversation.attachments = [ChatAttachment(path: folder + "/shot.png", kind: .image)]
        check(state.title(.keepPrompt) == "Keep Unsent Message as a Prompt…", "With words in the field it keeps those")
        state.perform(.keepPrompt)
        check(await commandSoon { state.prompting?.text == "Explain ___ in plain words." && state.prompting?.files == 1 } && conversation.draft == "Explain ___ in plain words." && conversation.attachments.count == 1, "and leaves the field as it is")
        check(state.quitQuestion?.contains("prompt") != true, "A sheet that nothing was changed in is no reason to ask before a quit: \(state.quitQuestion ?? "-")")
        state.prompting?.text += " And say why."
        check(state.quitQuestion?.hasSuffix("What you changed in the prompt isn’t saved.") == true, "One with other words is: \(state.quitQuestion ?? "-")")
        state.prompting?.close()
        conversation.attachments = []
        conversation.draft = ""

        // The bubble's menu for VoiceOver, on the person's message and on one of the app's.
        for (text, offered) in [("Look over the diff.", true), (CheckMessage.text(CheckRun(ProjectCheck(command: "npm test"), state: .failed(1), took: 3, output: "1 failed")) ?? "", false), ("", false)] {
            var kept: [KeepablePrompt] = []
            let bubble = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
            bubble.isReleasedWhenClosed = false
            bubble.contentView = NSHostingView(rootView: ChatUserBubble(message: ChatUserMessage(text: text), folder: folder, id: "m", conversation: conversation) { kept.append($0) })
            try await settle(bubble)
            var actions: [NSAccessibilityCustomAction] = []
            func walk(_ item: Any, _ depth: Int = 0) {
                guard depth < 40, let object = item as? NSObject else { return }
                let node = unsafeBitCast(object, to: PromptNode.self)
                if object.responds(to: #selector(PromptNode.accessibilityCustomActions)) { actions += node.accessibilityCustomActions?() ?? [] }
                if object.responds(to: #selector(PromptNode.accessibilityChildren)) { for child in node.accessibilityChildren?() ?? [] { walk(child, depth + 1) } }
            }
            walk(bubble)
            let action = actions.first { $0.name == "Keep as a Prompt…" }
            check((action != nil) == offered, "Keep as a Prompt is on a message with words of the person's, and only there: \(actions.map(\.name)) · “\(text.prefix(20))”")
            if let action { _ = action.handler?(); check(kept.first?.words == text || action.handler == nil, "and hands its words on") }
            // A right-click on the words themselves.
            if offered {
                func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
                let catcher = views(bubble.contentView!).compactMap { $0 as? ChatBubbleMenu.Catcher }.first
                check(catcher != nil && catcher!.bounds.width > 60, "The words have their catcher: \(String(describing: catcher?.frame))")
                if let catcher {
                    let middle = catcher.convert(NSPoint(x: catcher.bounds.midX, y: catcher.bounds.midY), to: nil)
                    func click(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
                        NSEvent.mouseEvent(with: type, location: middle, modifierFlags: flags, timestamp: 0, windowNumber: bubble.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                    }
                    func taker(_ event: NSEvent) -> NSView? { catcher.event = { event }; return bubble.contentView!.hitTest(bubble.contentView!.superview!.convert(middle, from: nil)) }
                    check(taker(click(.rightMouseDown)) === catcher && taker(click(.leftMouseDown, .control)) === catcher && taker(click(.leftMouseDown)) !== catcher,
                          "A click for a menu on the words is the message's, and every other goes to the text: \(String(describing: taker(click(.rightMouseDown))))")
                    // One menu, with nothing selected and with something: once a word was selected, the message's was gone for good.
                    let words = taker(click(.leftMouseDown))
                    for selected in [false, true] {
                        // macOS 26 has a field there, with an editor in it once something is selected.
                        if selected { if let field = words as? NSTextField { field.selectText(nil) } else { words?.perform(#selector(NSText.selectAll(_:)), with: nil) } }
                        let before = bubble.firstResponder
                        check(taker(click(.rightMouseDown)) === catcher, "A click for a menu on the words is the message's, whatever is selected in them")
                        let menu = catcher.menu(for: click(.rightMouseDown)), titles = menu?.items.map(\.title) ?? []
                        check(titles.prefix(4) == ["Copy Message", "Keep as a Prompt…", "", "Copy Conversation as Markdown"] && titles.filter { $0 == "Copy Message" }.count == 1 && titles.last?.isEmpty == false && (titles.contains("Copy") || !selected && titles.count == 4),
                              "and has the message's items on top and macOS's own below, selected \(selected): \(titles)")
                        menu?.update()
                        if let copy = menu?.items.first(where: { $0.title == "Copy" }) {
                            let target = copy.target as? NSView
                            check(target != nil && words != nil && target!.isDescendant(of: words!) && copy.isEnabled == selected, "Copy is of what is selected in the message, and of nothing else: \(String(describing: copy.target)), \(copy.isEnabled)")
                        }
                        func loose(_ menu: NSMenu) -> [String] { menu.items.flatMap { item in item.submenu.map(loose) ?? (item.action != nil && item.target == nil ? [item.title] : []) } }
                        check(menu.map(loose) == [], "No item goes to the field that has the keyboard: \(menu.map(loose) ?? [])")
                        check(bubble.firstResponder === before, "and the menu takes the keyboard from nobody")
                    }
                    kept = []
                    let menu = catcher.menu(for: click(.rightMouseDown))
                    if let menu { menu.performActionForItem(at: menu.indexOfItem(withTitle: "Keep as a Prompt…")) }
                    check(kept.first?.words == text, "Keep as a Prompt does it from there")
                }
            }
            bubble.contentView = nil
            bubble.close()
        }
    }

    // MARK: On a project's page

    private static func promptPage(_ base: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        for surface in [ChatSurface.chat, .terminal] {
            let mac = try await PageMac(base, "page-\(surface)", projects: ["shop", "notes"], surface: surface), state = mac.state, desk = try PromptDesk(base, "page-\(surface)")
            state.kept.shelf = desk.shelf
            mac.open("shop")
            guard let conversation = state.draft?.conversation else { check(false, "The page has a field"); continue }
            let field = PromptField(ProjectDetail(state: state), conversation, CGSize(width: 900, height: 700))
            await field.ready()
            await field.type("/")
            check(!field.says.contains("Kept prompts") && (surface == .chat || !field.says.contains("Commands")), "\(surface): without a prompt the page's field is as it was")
            try desk.put("check-diff.md", "Look over the diff before I commit.")
            try desk.put("new-page.md", "Add a page for ___.")
            try desk.put("diff.md", "My diff")
            try desk.put("release.md", "Write the notes.", mac.path("shop"))
            await field.type("/")
            check(await commandSoon { field.says.contains("Kept prompts") } && (surface == .chat || !field.says.contains("Skills and commands")), "\(surface): the page lists the kept prompts\(surface == .chat ? "" : ", and of the harness's commands none"): \(field.says.filter { $0.hasPrefix("/") })")
            await field.type("/new")
            await field.enter()
            check(conversation.draft == "Add a page for ___." && field.chosen == "___", "\(surface): Return writes it: \(conversation.draft), “\(field.chosen)”")
            await field.type("/check-diff only cart.ts")
            check(elements(field.window).contains { $0.role == "AXButton" && $0.text == "Insert" }, "\(surface): the button says so")
            await field.enter()
            check(conversation.draft == "Look over the diff before I commit.\n\nonly cart.ts", "\(surface): also by its name: \(conversation.draft)")
            await field.type("/zzz")
            check(surface == .chat || !field.says.contains("Commands"), "\(surface): a name nobody has opens no list where the harness's own isn't known")
            await state.settled()
            check(state.terminals.chats.isEmpty && mac.engines.isEmpty && mac.first == nil && mac.handed.get().isEmpty, "\(surface): no chat has begun of it: \(state.terminals.chats.count), \(mac.engines.count), \(mac.first ?? "-")")
            // Run Later takes the words, not the name.
            conversation.draft = "/check-diff tonight"
            state.perform(.sendLater)
            check(await commandSoon { conversation.draft == "Look over the diff before I commit.\n\ntonight" } && state.later.list.tasks.isEmpty, "\(surface): the night's list takes the prompt's words, not its name: \(conversation.draft)")
            await field.type("/ne")
            state.perform(.sendLater)
            check(await commandSoon { conversation.draft == "Add a page for ___." } && state.later.list.tasks.isEmpty, "\(surface): nor the letters of one that is chosen in the list: \(conversation.draft), \(state.later.list.tasks.map(\.message))")
            if surface == .chat {
                await field.type("/zz")
                state.perform(.sendLater)
                await state.settled()
                check(conversation.draft == "/zz" && state.later.list.tasks.isEmpty && state.notice.hasPrefix("Nothing was put on the list."), "chat: with none chosen nothing goes there: \(conversation.draft), \(state.notice)")
                state.notice = ""
            }
            // Another project's page has its own.
            mac.open("notes")
            await state.kept.read(mac.path("notes")).value
            check(state.kept.list(mac.path("notes")).map(\.name) == ["check-diff", "diff", "new-page"], "\(surface): another project's page doesn't have the shop's")
            mac.open("shop")
            // Return again begins the chat with the words.
            conversation.draft = "/check-diff"
            await field.ready()
            state.begin(state.draft!)
            check(await commandSoon { conversation.draft == "Look over the diff before I commit." }, "\(surface): however the page is asked to begin, the name is written out first: \(conversation.draft)")
            state.begin(state.draft!)
            await state.settled()
            if surface == .chat {
                check(await commandSoon(.seconds(10)) { await mac.engines.last?.asked.contains("send Look over the diff before I commit.") == true }, "chat: Return then begins the chat with the words")
            } else {
                check(await commandSoon(.seconds(10)) { mac.first?.hasSuffix("Look over the diff before I commit.") == true }, "terminal: Return then opens the terminal with the words: \(mac.first ?? "-")")
            }
            field.end()
            await mac.end()
        }
    }

    // MARK: The sheet

    private static func promptSheetEditor(_ desk: PromptDesk, _ text: String, files: Int = 0, project: String? = "/s/coffee-store") -> KeepPromptEditor {
        KeepPromptEditor(text: text, files: files, project: project, everywhere: desk.shelf.list(nil), own: project.map { desk.shelf.list($0) } ?? [], owners: ChatCommand.owners(first: "codex"), shelf: desk.shelf)
    }
    private static func promptSheet(_ base: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let desk = try PromptDesk(base, "sheet")
        func shown(_ editor: KeepPromptEditor, _ room: CGFloat = .infinity) async throws -> (window: NSWindow, all: [Element]) {
            let host = NSHostingView(rootView: KeepPromptSheet(editor: editor, room: room)), window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            try await settle(window)
            window.setContentSize(host.fittingSize)
            try await settle(window)
            return (window, elements(window))
        }
        // Everything at once, in the smallest window: nothing is cut, and the buttons are in it.
        for room in [LauncherLayout.minimum.height - 52, CGFloat.infinity] {
            let all = promptSheetEditor(desk, "Deploy it with API_KEY=q9Zx81mmPwLt00aa and say so. " + String(repeating: "Then look at the page once more. ", count: 60), files: 2)
            all.show(fault: "Not kept: Permission denied.")
            await all.look()
            let (window, found) = try await shown(all, room), bounds = window.contentView!.window!.frame
            let tall = window.contentView!.fittingSize.height
            check(tall <= room + 0.5 && abs(window.contentView!.fittingSize.width - KeepPromptSheet.width) < 1, "The sheet is no taller than its window: \(tall) of \(room)")
            for words in ["Keep as a Prompt", "/deploy-api-key-say writes it into the field of any chat.", "Write ___ where something is to be filled in.", "Only the words are kept, not the 2 files.", "This looks like it holds a key or a password.", "Not kept: Permission denied."] {
                let place = found.first { $0.text.contains(words) && $0.frame.height > 0 }
                check(place.map { bounds.insetBy(dx: -1, dy: -1).contains($0.frame) } == true, "\(room) points: it says “\(words)”, whole")
            }
            for button in ["Cancel", "Keep", "Take It Out"] {
                check(found.first { $0.role == "AXButton" && $0.text == button }.map { $0.enabled && bounds.contains($0.frame) } == true, "\(room) points: \(button) is there")
            }
            window.contentView = nil
            window.close()
        }
        // The name is chosen as the sheet opens, and Return keeps.
        let editor = promptSheetEditor(desk, "Look over the diff.")
        var closed = 0
        editor.close = { closed += 1 }
        let (window, found) = try await shown(editor)
        check(!found.contains { $0.role == "AXButton" && ["Move to Trash", "Show in Finder"].contains($0.text) }, "A new prompt has nothing to throw away")
        check(await commandSoon { (window.firstResponder as? NSTextView).map { $0.string == "look-over-diff" && $0.selectedRange() == NSRange(location: 0, length: 14) } == true }, "The name is chosen as the sheet opens, so that typing takes its place: \(String(describing: window.firstResponder))")
        func key(_ code: UInt16, _ letter: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
        }
        _ = window.contentView?.performKeyEquivalent(with: key(36, "\r", .command))
        check(await commandSoon { closed == 1 } && desk.text("look-over-diff") == "Look over the diff.", "⌘Return keeps, wherever the keyboard is")
        window.contentView = nil
        window.close()
        // Edit Prompt.
        let prompt = desk.shelf.list(nil)[0], edit = KeepPromptEditor(prompt, read: KeptShelf.read(prompt.file)!, project: "/s/coffee-store", everywhere: desk.shelf.list(nil), own: [], owners: [:], shelf: desk.shelf)
        var left = 0
        edit.close = { left += 1 }
        let (other, its) = try await shown(edit)
        check(its.contains { $0.text == "Edit Prompt" } && ["Move to Trash", "Show in Finder", "Cancel"].allSatisfy { button in its.contains { $0.role == "AXButton" && $0.text == button && $0.enabled } }
              && its.first { $0.role == "AXButton" && $0.text == "Save" }?.enabled == false, "Edit Prompt has its own buttons, and Save is off: \(its.filter { $0.role == "AXButton" }.map(\.text))")
        edit.text = "Look over the diff, and the checks."
        try await settle(other)
        _ = other.contentView?.performKeyEquivalent(with: key(53, "\u{1B}"))
        let asked = edit.leaving
        // Before the question itself comes up: these windows are never shown.
        edit.leaving = nil
        check(asked == .close && left == 0, "Escape asks before a changed text goes: \(String(describing: asked)), \(left)")
        edit.text = "Look over the diff."
        try await settle(other)
        _ = other.contentView?.performKeyEquivalent(with: key(53, "\u{1B}"))
        check(await commandSoon { left == 1 } && desk.text("look-over-diff") != nil, "Escape closes it, and nothing has changed")
        other.contentView = nil
        other.close()
    }
}
@objc private protocol PromptNode {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityCustomActions() -> [NSAccessibilityCustomAction]?
}

// MARK: The pictures

extension Tests {
    /// The list over a composer, wide and narrow, and the sheet in each of its states: SHELLSTAR_RENDER_ONLY=prompts.
    static func renderPrompts(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let root = fm.temporaryDirectory.appendingPathComponent("shellstar-prompts-" + UUID().uuidString), desk = try PromptDesk(root, "pictures"), shop = home + "/Sites/coffee-store"
        defer { try? fm.removeItem(at: root) }
        func draw(_ name: String, width: CGFloat? = nil, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24).background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Prompts-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        try desk.put("check-diff.md", "Look over the diff before I commit. Say only what is wrong, the worst first, each with its file and line.")
        try desk.put("plain-words.md", "Explain ___ to me in plain words, without code.")
        try desk.put("release.md", "Write the release notes from the commits since the last tag.")
        try desk.put("new-page.md", "Add a page for ___ like the ones in src/pages, with a test.", shop)
        let kept = desk.shelf.prompts(shop).map(\.command), vibe = ChatCommand.menu(engine: [ChatCommand(name: "compact", description: "", kind: .engine)], harness: "vibe")
        let actions = ChatKeptActions(edit: { _ in }, editChosen: {}, show: { _ in }, trash: { _ in })
        try draw("list", width: 548, ChatSlashMenuView(menu: ChatSlashMenu(commands: vibe + kept, query: ""), selected: 0, keeps: actions))
        try draw("list-narrow", width: 388, ChatSlashMenuView(menu: ChatSlashMenu(commands: vibe + kept, query: ""), selected: 1, keeps: actions))
        try draw("list-matches", width: 548, ChatSlashMenuView(menu: ChatSlashMenu(commands: vibe + kept, query: "re"), selected: 0, keeps: actions))
        // Nothing chosen: no name begins so. And one that can't be used, on its own and chosen.
        let wide = vibe + kept + [ChatCommand(name: "team-onboarding", description: "Welcome somebody to the project", kind: .prompt)]
        try draw("list-unchosen", width: 548, ChatSlashMenuView(menu: ChatSlashMenu(commands: wide, query: "big"), selected: -1, keeps: actions))
        try desk.put("big.md", String(repeating: "x", count: 210_000))
        let all = vibe + desk.shelf.prompts(shop).map(\.command)
        try draw("list-unusable", width: 548, ChatSlashMenuView(menu: ChatSlashMenu(commands: all, query: ""), selected: 0, keeps: actions))
        try draw("list-unusable-chosen", width: 388, ChatSlashMenuView(menu: ChatSlashMenu(commands: all, query: "big"), selected: 0, keeps: actions))
        try fm.removeItem(at: desk.prompts.appendingPathComponent("big.md"))
        func sheet(_ editor: KeepPromptEditor) -> some View {
            KeepPromptSheet(editor: editor).background(Color(nsColor: .windowBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
        }
        func editor(_ name: String? = nil, _ text: String = "Look over the diff before I commit. Say only what is wrong, the worst first, each with its file and line.", files: Int = 0) -> KeepPromptEditor {
            let editor = promptSheetEditor(desk, text, files: files, project: shop)
            if let name { editor.name = name }
            let done = Shared(false)
            Task { await editor.look(); done.set(true) }
            let end = Date().addingTimeInterval(5)
            while !done.get(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            return editor
        }
        try draw("sheet", sheet(editor()))
        try draw("sheet-harness", sheet(editor("diff")))
        try draw("sheet-replace", sheet(editor("check-diff", files: 2)))
        try draw("sheet-key", sheet(editor("deploy", "Deploy it with API_KEY=q9Zx81mmPwLt00aa and say so.")))
        let project = editor("release")
        project.here = true
        try draw("sheet-project", sheet(project))
        let prompt = desk.shelf.list(nil)[0], edit = KeepPromptEditor(prompt, read: KeptShelf.read(prompt.file)!, project: shop, everywhere: desk.shelf.list(nil), own: desk.shelf.list(shop), owners: [:], shelf: desk.shelf)
        try draw("sheet-edit", sheet(edit))
        edit.text += " Leave the tests out."
        edit.show(changed: true)
        try draw("sheet-changed", sheet(edit))
        let away = desk.root.appendingPathComponent("dotfiles.md")
        try Data("Look over the diff.".utf8).write(to: away)
        try fm.createSymbolicLink(at: desk.prompts.appendingPathComponent("linked.md"), withDestinationURL: away)
        let linked = desk.shelf.list(nil).first { $0.link }!
        try draw("sheet-link", sheet(KeepPromptEditor(linked, read: KeptShelf.read(linked.file)!, project: shop, everywhere: [], own: [], owners: [:], shelf: desk.shelf)))
    }
}
