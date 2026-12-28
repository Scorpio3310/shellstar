import AppKit
import SwiftUI

/// Kept prompts: their names and files, what `/name` does in the composer, on a project's page and in the field of a chat that opens
/// in a terminal, and the sheet that keeps, changes and throws away. Every one of them in a home of its own.
/// SHELLSTAR_TEST_ONLY=prompts runs these alone, SHELLSTAR_RENDER_ONLY=prompts draws the list and the sheet. With
/// SHELLSTAR_TEST_WITHOUT=harness, call, quote, link, changed, fresh, trash, bare or parted one rule is taken away: some of these fall.
extension Tests {
    static func keptPrompts(_ root: URL) async throws {
        let base = root.appendingPathComponent("prompts-checks")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        promptNames()
        promptWords()
        try promptFiles(base)
        try promptFolders(base)
        try promptMany(base)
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
        check(KeptPrompt.suggested(for: "Look over the diff before I commit.") { _ in false } == "look-over-the" && KeptPrompt.suggested(for: "Internationalization documentation, please") { _ in false } == "internationalization"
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
        check(CheckMessage.isOne(failed) && KeptPrompt.words(of: failed) == nil, "nor a failure that the app sent back")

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
        let listed = Dictionary(uniqueKeysWithValues: shelf.list(nil).map { ($0.name, $0.file.lastPathComponent) })
        check(listed["my-notes"] == "my-notes.md" && listed["my-notes-2"] == "My Notes.md" && listed["črta"] != nil, "A file with another name has the prompt's it comes to, and the next one where that is taken: \(listed)")
        check(["empty", "secret", "hidden", "notes", "binary", "big", "pipe", "folder"].allSatisfy { listed[$0] == nil || $0 == "hidden" }, "Without words, hidden, too long, no text or no file, it is left out: \(listed.keys.sorted())")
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
        check(linked.link && desk.text("linked") == "Linked words" && shelf.list(nil).map(\.name) == ["linked", "own"], "A link to a text is a prompt, and one to nowhere is none: \(shelf.list(nil).map(\.name))")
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
        check(refused == .link("prompts") && (try? fm.contentsOfDirectory(atPath: real.path).sorted()) == had && refused?.localizedDescription == "the folder prompts is a link to another place, and Shellstar writes only in its own.", "and never written: \(String(describing: refused))")
        try fm.removeItem(at: desk.prompts)
        try fm.moveItem(at: real, to: desk.prompts)
        let shop = desk.root.appendingPathComponent("coffee-store").path, notes = desk.root.appendingPathComponent("notes").path
        for folder in [shop, notes] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try fm.createSymbolicLink(at: shelf.folder(notes), withDestinationURL: away)
        check(fault { try shelf.keep("Words", as: "new", for: notes, over: nil) } == .link(KeptShelf.folder(notes)) && !fm.fileExists(atPath: away.appendingPathComponent("new.md").path), "nor through a project's folder that is one")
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
        check(read < .seconds(2), "and none of it takes long: \(read)")
        try desk.put("prompt-0.md", String(repeating: "x", count: KeptPrompt.longest + 1))
        for index in 101 ... 260 { try desk.put("prompt-\(index).md", "Number \(index)") }
        check(shelf.list(nil).count == KeptPrompt.most && shelf.list(nil).first?.name == "prompt-1", "Of more than two hundred the first are read")
    }
}
