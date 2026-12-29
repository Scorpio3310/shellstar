import AppKit
import Carbon.HIToolbox
import SwiftUI

// Chats without a project: their folder, what the first chat there runs on, how one starts and goes on in a project, the
// files that go along, and the shortcut with its small window. SHELLSTAR_TEST_ONLY=loosechats runs these alone, and
// SHELLSTAR_RENDER_ONLY=loosechats draws the pictures of every state, with made-up data.
//
// No check touches the person's folder of chats, takes a shortcut on this Mac, or shows a window: the program stops with
// FAILED when one tries, and a check here makes it try.
extension Tests {
    static func looseChats(_ temp: URL) async throws {
        // What the app's code does when a check forgot its folder or its keys: this program again, asked to forget them.
        switch getenv("SHELLSTAR_LOOSE_PROBE").map({ String(cString: $0) }) {
        case "folder":
            unsetenv(LooseChats.variable)
            print("PROBED \(LooseChats.folder)")
            exit(0)
        case "keys":
            print("PROBED \(ShortcutPort.macOS.take(QuickShortcut(code: 49, modifiers: [.control, .option]), true))")
            exit(0)
        default: break
        }
        let before = getenv(LooseChats.variable).map { String(cString: $0) }
        defer { if let before { setenv(LooseChats.variable, before, 1) } else { unsetenv(LooseChats.variable) } }
        let root = URL(fileURLWithPath: ChatChanges.resolved(temp.path)).appendingPathComponent("loose")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try looseGuards(root)
        try looseFolder(root)
        looseChoices()
        try looseTrust(root)
        try looseCopies(root)
        try looseRace(root)
        looseSummary()
        try await looseStarts(root)
        try await looseWords(root)
        try await looseGoesOn(root)
        try await looseGiven(root)
        looseShortcut()
        try looseKeeper(root)
        try await looseWindow(root)
        try await looseKeys(root)
        try await looseAsks(root)
        try await looseSmall(root)
        try await looseWired(root)
        try looseBrings(root)
        try await looseAdds(root)
        try looseKept(root)
    }

    // MARK: The checks' own safety

    private static func looseGuards(_ root: URL) throws {
        for (probe, words) in [("folder", "a check asked for the folder of the chats without \(LooseChats.variable)"), ("keys", "a check would take a shortcut on this Mac")] {
            let process = Process(), pipe = Pipe()
            process.executableURL = Bundle.main.executableURL
            var values = ProcessInfo.processInfo.environment
            values["SHELLSTAR_TEST_ONLY"] = "loosechats"
            values["SHELLSTAR_LOOSE_PROBE"] = probe
            values["HOME"] = root.path
            process.environment = values
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            check(process.terminationStatus == 1 && said.contains("FAILED: " + words) && !said.contains("PROBED"), "A check that forgets its stand-in fails: \(probe)")
        }
        let real = LooseChats.place(nil)
        check(!(LooseChats.unfit(root.path + "/Chats", homes: [home]) != nil) && LooseChats.unfit(nil) != nil && LooseChats.unfit("") != nil && LooseChats.unfit("Chats") != nil,
              "The checks' folder is named by its whole path")
        check([real, real + "/", real + "/inside", (real as NSString).deletingLastPathComponent, home].allSatisfy { LooseChats.unfit($0) != nil },
              "It is never the person's, one in it or one around it")
        let link = root.appendingPathComponent("home-link").path
        symlink(home, link)
        check(LooseChats.unfit(link + "/Library/Application Support/Shellstar/Chats") != nil, "Nor the person's by a link")
    }

    // MARK: The folder

    private static func mode(_ path: String) -> Int { ((try? fm.attributesOfItem(atPath: path))?[.posixPermissions] as? Int) ?? -1 }
    private static func refusal(_ folder: String) -> String? {
        do { try LooseChats.prepare(folder); return nil } catch { return error.reason }
    }

    private static func looseFolder(_ root: URL) throws {
        check(LooseChats.place(nil, home: "/Users/person") == "/Users/person/Library/Application Support/Shellstar/Chats"
              && LooseChats.place("", home: "/h") == LooseChats.place(nil, home: "/h") && LooseChats.place("else/where", home: "/h") == LooseChats.place(nil, home: "/h")
              && LooseChats.place("/Volumes/Work/Chats//", home: "/h") == "/Volumes/Work/Chats",
              "The folder is Chats in the app's own place in the Library, or the one that is named by its whole path")
        let folder = root.appendingPathComponent("Library/Application Support/Shellstar/Chats").path
        setenv(LooseChats.variable, folder, 1)
        check(LooseChats.folder == folder && !fm.fileExists(atPath: folder) && Project(path: folder).name == "Chats", "It is not made before the first chat, and gives the project its name")
        let made = try LooseChats.prepare()
        check(made == folder && mode(folder) == 0o700 && mode((folder as NSString).deletingLastPathComponent) == 0o700, "It is made for the person alone")
        try "mine".write(toFile: folder + "/notes.md", atomically: true, encoding: .utf8)
        chmod(folder, 0o755)
        try LooseChats.prepare()
        check(mode(folder) == 0o755 && (try? String(contentsOfFile: folder + "/notes.md", encoding: .utf8)) == "mine", "One that is there stays as the person has it")
        try fm.removeItem(atPath: folder)
        try LooseChats.prepare()
        check(mode(folder) == 0o700, "Deleted meanwhile, it is made again")

        let blocked = root.appendingPathComponent("blocked"), inside = blocked.appendingPathComponent("Shellstar/Chats").path
        try fm.createDirectory(at: blocked, withIntermediateDirectories: true)
        chmod(blocked.path, 0o500)
        check(refusal(inside) == "\(appName) may not write in \(shortened(blocked.path)).", "Where nothing may be written it says so: \(refusal(inside) ?? "-")")
        chmod(blocked.path, 0o700)
        try "a file".write(toFile: blocked.path + "/Shellstar", atomically: true, encoding: .utf8)
        check(refusal(inside) != nil && refusal(blocked.path + "/Shellstar") == "A file is in its place: \(shortened(blocked.path + "/Shellstar")).", "A file in its place stays, and is named")
        let away = blocked.appendingPathComponent("away").path
        symlink("/Volumes/not-connected/Chats", away)
        check(refusal(away)?.hasSuffix("is a link to a folder that isn't there.") == true && !fm.fileExists(atPath: away), "A link to a disk that is away is not replaced by an empty folder")
        let moved = blocked.appendingPathComponent("Moved").path, link = blocked.appendingPathComponent("Chats").path
        try fm.createDirectory(atPath: moved, withIntermediateDirectories: false)
        symlink(moved, link)
        check(refusal(link) == nil, "A link to a folder that is there is good")
        check(LooseChats.words(ENOSPC, "/") == "The disk is full." && LooseChats.Refusal(reason: "The disk is full.").errorDescription == "Could not make the folder for chats. The disk is full.",
              "A full disk is called one")

        // Which folder it is.
        let twin = root.appendingPathComponent("Sites/Chats").path
        try fm.createDirectory(atPath: twin, withIntermediateDirectories: true)
        let way = root.appendingPathComponent("way").path
        symlink((folder as NSString).deletingLastPathComponent, way)
        check(LooseChats.is(folder) && LooseChats.is(folder + "/") && LooseChats.is(way + "/Chats"), "It is known by its path, and by one with a link in it")
        check(!LooseChats.is(twin) && !LooseChats.is(folder + "/my-app") && !LooseChats.is("") && !LooseChats.is((folder as NSString).deletingLastPathComponent),
              "Another folder called Chats, and a folder in it, are projects of their own")
    }

    // MARK: What the first chat runs on

    private static func looseChoices() {
        func harnesses(_ ids: [String], broken: [String] = []) -> [Harness] {
            Harness.known.map { known in
                var harness = known
                harness.installed = ids.contains(known.id)
                if broken.contains(known.id) { harness.unavailable = "Not on this engine" }
                return harness
            }
        }
        func pick(_ ids: [String], last: [String] = ["claude"], broken: [String] = [], limit: Int? = nil) -> String? {
            LooseChats.harness(of: harnesses(ids, broken: broken), last: last, limit: limit)
        }
        check(pick(["claude", "codex", "pi"], last: ["codex", "claude"]) == "pi", "The first chat takes Pi when it is there")
        check(pick(["claude", "codex"], last: ["codex", "claude"]) == "codex" && pick(["claude", "codex", "pi"], last: ["codex"], broken: ["pi"]) == "codex",
              "else the harness used last, also where Pi can't run on the engine")
        check(pick(["qwen", "openclaw"], last: ["claude"]) == "qwen" && pick(["openclaw"]) == "openclaw" && pick([]) == nil,
              "Where that one is not installed, one with a Chat view, else any; with none, none")
        check(pick(["claude", "goose"], last: ["claude"], limit: 16 << 10) == "goose" && pick(["claude"], last: ["claude"], limit: 16 << 10) == nil && pick(["claude"], limit: 1 << 20) == "claude",
              "One that needs a longer context window than any model has is passed over")

        func model(_ id: String, loaded: Bool = false, blocked: Bool = false, size: Int = 1, remote: String? = nil) -> Model {
            Model(id: id, alias: "", loaded: loaded, loading: false, favorite: false, limit: 131_072, reason: "", blocked: blocked, estimated: false, size: size, remote: remote)
        }
        func choose(_ models: [Model], _ last: [String] = []) -> String? {
            var catalog = Catalog(state: .ready, models: models)
            catalog.ceiling = 100
            return LooseChats.model(in: catalog, last: last)?.id
        }
        let models = [model("a"), model("b", loaded: true), model("c")]
        check(choose(models, ["gone", "c", "a"]) == "c" && choose(models) == "b" && choose([model("a", size: 200), model("c")]) == "c" && choose([model("a", size: 200)]) == "a",
              "Its model is the one used last, else one that is loaded, else the first that fits in memory")
        check(choose([model("a", blocked: true), model("c")], ["a"]) == "c" && choose([model("a", blocked: true)]) == nil, "never one the harness can't use")
        check(choose([model("cloud", loaded: true, remote: "ollama.com"), model("c")], ["cloud"]) == "c" && choose([model("cloud", remote: "ollama.com")], ["cloud"]) == nil,
              "nor one that sends the words to another computer: that is for the person to choose")

        func need(server: Bool = true, harness: Bool = true, models: Bool = true) -> [Requirement] {
            [Requirement(kind: .server, text: "", met: server), Requirement(kind: .harness, text: "", met: harness), Requirement(kind: .models, text: "", met: models)]
        }
        check(LooseChats.ready(need()) && !LooseChats.ready(need(server: false)) && !LooseChats.ready(need(harness: false))
              && !LooseChats.ready(need(models: false)) && !LooseChats.ready([]),
              "Before there is a project the small window begins no chat until the engine, the harness and a model are there")
        check(LooseChats.ready(need() + [Requirement(kind: .settings, text: "", met: false)]), "A fourth row, about Claude Code's settings, does not keep it off")
        let names = ["Qwen4-35B-A3B-oQ6e-mtp": "Qwen4-35B", "Qwen3.8-27B-oQ4e-mtp": "Qwen3.8-27B", "llama3.1:8b-instruct": "llama3.1:8b", "org/gpt-oss-20b": "gpt-oss-20b",
                     "phi-3.5b.gguf": "phi-3.5b", "mini": "mini", "": "", "Kimi-K3-Base": "Kimi-K3-Base"]
        check(names.allSatisfy { LooseChats.short($0.key) == $0.value }, "A model is called by its name and size where there is little room: \(names.keys.map(LooseChats.short))")
    }

    private static func looseTrust(_ root: URL) throws {
        let folder = root.appendingPathComponent("trust/Chats").path, other = root.appendingPathComponent("trust/other").path
        setenv(LooseChats.variable, folder, 1)
        try LooseChats.prepare()
        try fm.createDirectory(atPath: other, withIntermediateDirectories: true)
        let none = root.appendingPathComponent("trust/none")
        let homes = ChatFolderTrust.Homes(claude: none.appendingPathComponent("c.json"), codex: none, copilot: none, qwen: none, person: root.path)
        let suite = "shellstar-loose-" + UUID().uuidString
        let record = ChatFolderTrust.Record(defaults: UserDefaults(suiteName: suite)!)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        func asked(_ harness: String, _ path: String) -> ChatFolderTrust? { LooseChats.asked(ChatFolderTrust.needed(harness: harness, folder: path, homes: homes, record: record), in: path) }
        let all = Harness.known.map(\.id)
        check(all.allSatisfy { asked($0, folder) == nil }, "No harness's first chat here asks whether the folder is trusted: \(all.filter { asked($0, folder) != nil })")
        check(asked("claude", other) != nil && asked("codex", other) != nil, "In another empty folder Claude Code and Codex ask, as before")
        try fm.createDirectory(atPath: folder + "/.claude", withIntermediateDirectories: true)
        try "{}".write(toFile: folder + "/.claude/settings.json", atomically: true, encoding: .utf8)
        check(asked("claude", folder)?.found == [".claude/settings.json"] && asked("codex", folder) == nil, "Once something there can run, it is asked about as in any folder")
    }

    // MARK: Copying

    private static func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private static func put(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    /// Everything under a folder, links as links, for a before and after.
    private static func picture(_ folder: URL) -> [String: String] {
        var found: [String: String] = [:]
        for case let name as String in fm.enumerator(atPath: folder.path) ?? FileManager.DirectoryEnumerator() {
            let url = folder.appendingPathComponent(name)
            if let link = try? fm.destinationOfSymbolicLink(atPath: url.path) { found[name] = "-> " + link; continue }
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            found[name] = info.st_mode & S_IFMT == S_IFREG ? text(url) ?? "?" : "folder"
        }
        return found
    }

    private static func looseCopies(_ root: URL) throws {
        let base = root.appendingPathComponent("copies"), chats = base.appendingPathComponent("Chats"), shop = base.appendingPathComponent("coffee-store"), secret = base.appendingPathComponent("secret")
        func copy(_ names: [String], to: URL? = nil) -> LooseCopy.Outcome? { try? LooseCopy.copy(names, from: chats.path, to: (to ?? shop).path) }
        try put("the plan", chats.appendingPathComponent("tasting-plan.md"))
        try put("new notes", chats.appendingPathComponent("notes.md"))
        try put("one", chats.appendingPathComponent("drafts/deep/one.md"))
        try put("#!/bin/sh", chats.appendingPathComponent("run.sh"))
        chmod(chats.appendingPathComponent("run.sh").path, 0o700)
        chmod(chats.appendingPathComponent("tasting-plan.md").path, 0o600)
        try put("the shop's notes", shop.appendingPathComponent("Notes.md"))
        try put("key", secret.appendingPathComponent("id"))

        let names = ["tasting-plan.md", "notes.md", "drafts/deep/one.md", "run.sh"]
        check(LooseCopy.look(names, from: chats.path, to: shop.path) == ["notes.md": .taken], "A look says which names are taken, whatever their case, and changes nothing")
        let first = copy(names)
        check(first?.copied == ["tasting-plan.md", "drafts/deep/one.md", "run.sh"] && first?.left == ["notes.md": .taken]
              && text(shop.appendingPathComponent("tasting-plan.md")) == "the plan" && text(shop.appendingPathComponent("drafts/deep/one.md")) == "one",
              "Files go along with their folders")
        check(text(shop.appendingPathComponent("Notes.md")) == "the shop's notes", "A file the project has is not written over")
        check(mode(shop.path + "/tasting-plan.md") == 0o644 && mode(shop.path + "/run.sh") == 0o755 && mode(shop.path + "/drafts") == 0o755, "They are as readable there as the project's own, and a script still runs")
        check(text(chats.appendingPathComponent("tasting-plan.md")) == "the plan" && copy(names)?.copied == [], "The chats' folder keeps its own; a second time nothing is copied")

        // Links, on either side.
        symlink(secret.path + "/id", chats.path + "/link.md")
        symlink(secret.path, chats.path + "/way")
        symlink("tasting-plan.md", chats.path + "/near.md")
        let links = ["link.md", "way/id", "near.md"]
        check(LooseCopy.look(links, from: chats.path, to: shop.path) == ["link.md": .link, "way/id": .link, "near.md": .link] && copy(links)?.copied == [],
              "A link in the chats' folder is not followed, wherever it goes")
        symlink(secret.path, shop.path + "/out")
        symlink(secret.path + "/not-there", shop.path + "/loose.md")
        try put("two", chats.appendingPathComponent("out/two.md"))
        try put("loose", chats.appendingPathComponent("loose.md"))
        try put("three", chats.appendingPathComponent("Notes.md.d/three.md"))
        try put("a file", shop.appendingPathComponent("Notes.md.d"))
        let outs = ["out/two.md", "loose.md", "Notes.md.d/three.md"]
        check(LooseCopy.look(outs, from: chats.path, to: shop.path) == ["out/two.md": .blocked("out"), "loose.md": .taken, "Notes.md.d/three.md": .blocked("Notes.md.d")]
              && copy(outs)?.copied == [] && picture(secret) == ["id": "key"], "A link in the project is not written through, nor is one that points nowhere")

        // Names that go elsewhere, and what isn't a file.
        mkfifo(chats.path + "/pipe", 0o600)
        let odd = ["../secret/id", "/etc/hosts", "drafts/../../secret/id", "./notes.md", "", "drafts//deep/one.md", "two\nlines", "pipe", "drafts"]
        check(LooseCopy.look(odd, from: chats.path, to: shop.path).values.allSatisfy { $0 == .unreadable } && copy(odd)?.copied == [] && copy(["nothing.md"])?.left == ["nothing.md": .gone],
              "Names that go up or start at the root, a folder and a pipe stay out, and nothing waits for the pipe")
        let running = [".git/hooks/pre-commit", ".claude/settings.json", ".mcp.json", ".MCP.json", "opencode.json", "sub/.vscode/tasks.json", ".envrc", ".git"]
        for name in running where name != ".git" && name != ".MCP.json" { try put("run me", chats.appendingPathComponent(name)) }
        check(LooseCopy.look(running, from: chats.path, to: shop.path).values.allSatisfy { $0 == .runs } && copy(running)?.copied == []
              && !fm.fileExists(atPath: shop.path + "/.git") && !fm.fileExists(atPath: shop.path + "/.mcp.json"),
              "What a harness or git would run in a project that is trusted already stays out")
        try put("dist/", chats.appendingPathComponent(".gitignore"))
        check(copy([".gitignore"])?.copied == [".gitignore"], "A hidden file that runs nothing goes along")

        // One that fails takes back what went before it, and nothing else.
        let half = base.appendingPathComponent("half")
        try put("theirs", half.appendingPathComponent("locked/theirs.md"))
        try put("four", chats.appendingPathComponent("locked/four.md"))
        chmod(half.path + "/locked", 0o500)
        let before = picture(half)
        do {
            _ = try LooseCopy.copy(["tasting-plan.md", "drafts/deep/one.md", "locked/four.md"], from: chats.path, to: half.path)
            check(false, "A folder that can't be written in stops the copy")
        } catch { check(error.reason == "\(appName) may not write in \(shortened(half.path)).", "A folder that can't be written in stops the copy, and is named: \(error.reason)") }
        check(picture(half) == before, "What was copied before is taken back, with the folders made for it: \(picture(half).keys.sorted())")
        chmod(half.path + "/locked", 0o700)
        let same = base.appendingPathComponent("same").path
        symlink(chats.path, same)
        do { _ = try LooseCopy.copy(["notes.md"], from: chats.path, to: same); check(false, "Into itself") } catch {
            check(error.reason == "This is the folder the chat is in. Choose another." && copy([], to: base.appendingPathComponent("gone")) == LooseCopy.Outcome(), "The chats' folder is no project to copy to, also by a link")
        }

        // Which files are offered.
        func change(_ path: String, deleted: Bool = false) -> DiffModel {
            DiffModel(path: path, hunks: [DiffModel.Hunk(oldStart: 0, newStart: 1, lines: [DiffModel.Line(kind: .added, text: "x")])], deleted: deleted)
        }
        let changes = [change(chats.path + "/a.md"), change("b/c.md"), change("./a.md"), change("gone.md", deleted: true), change("/etc/hosts"), change("../secret/id"), change("b/../d.md"), change(chats.path)]
        check(LooseChats.files(changes, in: chats.path).map(\.name) == ["a.md", "b/c.md", "d.md"] && LooseChats.files(changes, in: chats.path).first?.added == 1,
              "Offered are the files the chat changed in its folder, once each, without the ones it deleted")
        check(LooseCopy.Left.taken.words("coffee-store") == "coffee-store has one already, so this one is not copied", "The sheet names what stays out")
    }

    /// Another program puts something in a file's way just as it is made: that is never written over nor written through.
    private static func looseRace(_ root: URL) throws {
        let base = root.appendingPathComponent("race"), chats = base.appendingPathComponent("Chats"), shop = base.appendingPathComponent("shop"), secret = base.appendingPathComponent("secret")
        for name in ["a.md", "b.md", "way/c.md", "d.md"] { try put("copied", chats.appendingPathComponent(name)) }
        for folder in [shop, secret] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let outcome = try LooseCopy.copy(["a.md", "b.md", "way/c.md", "d.md"], from: chats.path, to: shop.path) { name in
            switch name {
            case "a.md": try? "theirs".write(to: shop.appendingPathComponent(name), atomically: false, encoding: .utf8)
            case "b.md": symlink(secret.path + "/b.md", shop.path + "/b.md")
            case "way/c.md": symlink(secret.path, shop.path + "/way")
            default: break
            }
        }
        check(outcome == LooseCopy.Outcome(copied: ["d.md"], left: ["a.md": .taken, "b.md": .taken, "way/c.md": .blocked("way")]) && text(shop.appendingPathComponent("a.md")) == "theirs"
              && picture(secret).isEmpty, "What another program puts there while files are copied stays as it is, and nothing goes through its links: \(outcome)")
    }

    private static func looseSummary() {
        let turns = [ChatTurn(id: "t1", items: [ChatItem(id: "u1", content: .user(ChatUserMessage(text: "Plan a tasting"))), ChatItem(id: "a1", content: .assistant(ChatText(text: "Here is\n\na plan.", streaming: false)))])]
        let whole = LooseChats.summary(turns: turns, plan: [ChatTodo(text: "Pick beans", status: .done)], title: "Plan a\ntasting night", harness: "Pi", copied: ["tasting-plan.md", "b.md"], left: ["notes.md"])
        check(whole.hasPrefix("This goes on from an earlier Pi chat without a project, “Plan a tasting night”. What it came to:\n\nWhat I asked, in order:\n1. Plan a tasting"),
              "The first message in the project says where it comes from: \(whole)")
        check(!whole.contains("in this folder,") && !whole.contains("context was nearly full") && whole.contains("- [done] Pick beans")
              && whole.contains("Its files, copied into this folder: tasting-plan.md, b.md.\nNot copied: notes.md.\n\nWhere it left off, the last reply:\n> Here is\n> \n> a plan.\n\nGo on from there."),
              "It names the files as they are there, before the last reply")
        let bare = LooseChats.summary(turns: turns, plan: nil, title: "", harness: "Pi", copied: [], left: [])
        check(bare.hasPrefix("This goes on from an earlier Pi chat without a project. What it came to:") && !bare.contains("copied"), "Without a title or files it says neither")
    }

    // MARK: Starting

    private static func soon(_ limit: Duration = .seconds(20), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    /// A window's state on a pretend Mac: its engine lists the usual models, and these harnesses are installed.
    @MainActor private final class LooseMac {
        let state: PickerState, folder: String, root: URL
        var engines: [FakeChatEngine] = []
        let installed: Shared<[String]>
        /// The engine doesn't answer.
        let off = Shared(false)

        init(_ root: URL, _ name: String, installed ids: [String], projects: [String] = [], catalog: Catalog.State = .ready) throws {
            self.root = root.appendingPathComponent(name)
            folder = self.root.appendingPathComponent("Library/Chats").path
            setenv(LooseChats.variable, folder, 1)
            for project in projects { try fm.createDirectory(at: self.root.appendingPathComponent(project), withIntermediateDirectories: true) }
            var setup = ChatSetup()
            setup.script = { "/usr/bin/false" }
            setup.shell = ChatShell(path: "/bin/sh", flags: [])
            setup.release = "1.0.0"
            setup.environment = ["HOME": self.root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
            setup.browser = { nil }
            setup.hooks = { nil }
            setup.network = { nil }
            let installed = Shared(ids)
            self.installed = installed
            var services = inert
            services.harnesses = { _, _ in Harness.known.map { var harness = $0; harness.installed = installed.get().contains($0.id); return harness } }
            let answer: @Sendable (String) -> Catalog = { tool in (try? Catalog.parse(list, tool: tool, settings: LocalSettings(), defaultID: large)) ?? Catalog(state: .invalid) }
            state = PickerState(store: Store(self.root.appendingPathComponent("settings")), handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] },
                                fetch: { [off] _, tool in off.get() ? Catalog(state: .offline) : answer(tool) }, services: services, setup: setup)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            state.terminals.chatMode.engine = { [weak self] chat, _ in
                let made = FakeChatEngine(harness: chat.tool)
                self?.engines.append(made)
                return made
            }
            state.optionHeld = { false }
            state.loose.patience = .zero
            state.catalog = catalog == .ready ? answer(Harness.standard) : Catalog(state: catalog)
        }
        func path(_ project: String) -> String { root.appendingPathComponent(project).path }
        func ready() async { state.setNewChats(.chat); await state.settled(); await state.survey(); await state.settled() }
        /// Every chat has ended and is closed.
        func end() async {
            state.terminals.endAll()
            _ = await soon { !self.state.terminals.busy }
            for chat in state.terminals.chats { state.terminals.close(chat) }
            _ = await soon { !self.state.terminals.busy }
        }
        /// The small window's Return.
        func start(_ words: LooseWords) async -> (chat: OpenChat?, took: Bool) {
            if case .started(let chat, let took) = await state.startLoose(words) { (chat, took) } else { (nil, false) }
        }
        /// Its page is on show, with nothing begun, and its field is to have the keyboard.
        var asks: Bool { state.path == folder && state.terminals.shownID == nil && state.screen == .projects }
        /// New Chat Without a Project, and what is said on its page: the chat it begins. Nil when the page doesn't come, or no chat does.
        func say(_ text: String = "Hi", after: () async -> Void = {}) async -> OpenChat? {
            await state.openLoose()
            await state.settled()
            guard asks else { return nil }
            state.settleDraft()
            state.draft?.conversation?.draft = text
            await after()
            return await enter()
        }
        /// Return in the page's field.
        func enter() async -> OpenChat? {
            guard let draft = state.draft else { return nil }
            let before = Set(state.terminals.chats.map(\.id))
            state.begin(draft)
            await state.settled()
            _ = await soon { self.state.terminals.chats.contains { !before.contains($0.id) } || !self.state.launching }
            return state.terminals.chats.first { !before.contains($0.id) }
        }
    }

    private static func looseStarts(_ root: URL) async throws {
        // A fresh Mac: nothing chosen, Claude Code and Pi installed, two models.
        let fresh = try LooseMac(root, "fresh", installed: ["claude", "pi"])
        await fresh.ready()
        check(fresh.state.projects.isEmpty && fresh.state.enabled(.looseChat) && !fm.fileExists(atPath: fresh.folder), "On a fresh Mac there is no folder")
        await fresh.state.openLoose()
        check(fresh.asks && fresh.state.tool == "pi" && fresh.state.chosen?.id == large && fresh.state.drafts.focus == fresh.folder && fresh.state.starts && fresh.state.projects.isEmpty && !fm.fileExists(atPath: fresh.folder),
              "New Chat Without a Project is the window's page as it is, and makes nothing: it, names Pi and the loaded model from the start, and its field gets the keyboard: \(fresh.state.tool) \(fresh.state.chosen?.id ?? "-") \(fresh.state.notice)")
        fresh.state.settleDraft()
        let empty = await fresh.enter()
        check(empty == nil && fresh.state.terminals.chats.isEmpty && fresh.engines.isEmpty && fresh.asks && !fm.fileExists(atPath: fresh.folder), "Return with nothing written begins nothing")
        fresh.state.draft?.conversation?.draft = "Which beans?"
        let first = await fresh.enter()
        let said = await soon { await fresh.engines.last?.asked.contains("send Which beans?") == true }
        check(first?.folder == fresh.folder && first?.tool == "pi" && first?.model == large && first?.surface == .chat && fresh.state.terminals.shown === first && said && fresh.engines.count == 1,
              "Written and sent, it is the first message of a chat with Pi on that model: \(first?.tool ?? "-") \(first?.model ?? "-") \(fresh.state.notice)")
        check(fresh.state.screen == .projects && fresh.state.installRequest == nil && first?.conversation?.folderTrust == nil && fresh.state.loose.refusal == nil
              && fm.fileExists(atPath: fresh.folder) && !fresh.state.starts && fresh.state.projects.map(\.path) == [fresh.folder],
              "with no model, no harness and no trust to choose; its folder is made now, and is a project")
        check(fresh.state.uses[fresh.folder] == "pi" && fresh.state.store.harnesses()[fresh.folder] == "pi" && fresh.state.store.assignments()[fresh.folder] == large
              && fresh.state.fallbackTool == "claude" && fresh.state.store.tool == "claude", "The folder keeps what it took, and new projects still start with their own")
        try "mine".write(toFile: fresh.folder + "/plan.md", atomically: true, encoding: .utf8)
        fresh.state.pickHarness("claude")
        await fresh.state.settled()
        let second = await fresh.say()
        check(second !== first && second?.tool == "claude", "After that it is the harness its page says")
        if let project = fresh.state.projects.first(where: { LooseChats.is($0.path) }) { fresh.state.edit(project, remove: true) }
        await fresh.end()
        for chat in fresh.state.terminals.chats { fresh.state.requestClose(chat) }
        await fresh.state.settled()
        check(text(URL(fileURLWithPath: fresh.folder + "/plan.md")) == "mine", "Closing the chats and removing the row from the history leaves the folder and its files")
        try fm.removeItem(atPath: fresh.folder)
        let third = await fresh.say()
        check(third?.folder == fresh.folder && fm.fileExists(atPath: fresh.folder) && fresh.state.projects.contains { $0.path == fresh.folder }, "The next chat makes the folder again and brings the row back")
        await fresh.end()

        // A first start with something missing: the page is there to write on, and nothing is made.
        let bare = try LooseMac(root, "bare", installed: ["pi"], catalog: .empty)
        await bare.ready()
        await bare.state.openLoose()
        bare.state.settleDraft()
        bare.state.draft?.conversation?.draft = "Which beans?"
        let without = await bare.enter()
        bare.state.show(.projects)
        check(without == nil && bare.asks && bare.state.starts && bare.state.projects.isEmpty && bare.state.draft?.conversation?.draft == "Which beans?" && !fm.fileExists(atPath: bare.folder),
              "Before there is a model one can write, and Return keeps the words: no chat, no project and no folder")
        let small = await bare.start(LooseWords(text: "Which beans?"))
        check(small.chat == nil && !small.took && !fm.fileExists(atPath: bare.folder), "nor from the small window")

        // A Mac in use, without Pi.
        let used = try LooseMac(root, "used", installed: ["claude", "codex"], projects: ["shop", "site"])
        try used.state.store.record(used.path("site"), time: 100, limit: 20)
        try used.state.store.record(used.path("shop"), time: 200, limit: 20)
        try used.state.store.assign(used.path("shop"), harness: "codex")
        try used.state.store.assign(used.path("shop"), model: medium)
        used.state.reload()
        await used.ready()
        async let one: Void = used.state.openLoose()
        async let two: Void = used.state.openLoose()
        _ = await (one, two)
        await used.state.settled()
        check(used.asks && used.state.tool == "codex" && used.state.chosen?.id == medium && used.state.terminals.chats.isEmpty,
              "Without Pi it takes what was used last, also when it is asked for twice at once: \(used.state.tool) \(used.state.chosen?.id ?? "-")")
        let codex = await used.say()
        check(codex?.tool == "codex" && codex?.model == medium && used.state.terminals.chats.count == 1, "and that is what its chat runs on")
        // Ones that can't start.
        used.state.show(.models)
        used.state.choose(used.path("shop"))
        used.state.show(.models)
        await used.state.openLoose()
        check(used.state.path == used.path("shop") && used.state.screen == .models, "While a sheet is up the page doesn't come, and the sheet stays")
        used.state.show(.projects)
        used.state.catalog = Catalog(state: .offline)
        await used.state.openLoose()
        check(used.asks && used.state.terminals.chats.count == 1, "With the engine off the page comes all the same, and says it")
        used.state.choose(used.path("shop"))
        await used.state.settled()
        used.state.catalog = Catalog(state: .checking)
        async let waiting = used.start(LooseWords(text: "Too late"))
        _ = await soon { LooseChats.is(used.state.path) }
        used.state.choose(used.path("site"))
        let left = await waiting
        check(left.chat == nil && !left.took && used.state.path == used.path("site") && used.state.terminals.chats.count == 1, "Gone elsewhere while the engine is asked, no chat of the small window comes after, and it keeps its words")
        // Gone while its first choices are being saved, for which another program holds the settings.
        try used.state.store.assign(used.folder, harness: nil)
        try used.state.store.assign(used.folder, model: nil)
        used.state.reload()
        used.state.catalog = (try? Catalog.parse(list, tool: used.state.tool, settings: LocalSettings(), defaultID: large)) ?? used.state.catalog
        let lock = open(used.state.store.file("state.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        check(lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0, "The settings are held")
        used.state.choose(used.path("site"))
        await used.state.settled()
        async let saving: Void = used.state.openLoose()
        _ = await soon { used.state.loose.starting }
        used.state.choose(used.path("shop"))
        flock(lock, LOCK_UN)
        close(lock)
        await saving
        await used.state.settled()
        check(used.state.path == used.path("shop") && used.state.terminals.chats.count == 1, "nor does the page, when the person went elsewhere while its choices are saved")
        await used.end()

        let full = try LooseMac(root, "full", installed: ["pi"])
        await full.ready()
        try fm.createDirectory(at: full.root.appendingPathComponent("Library"), withIntermediateDirectories: true)
        try "in the way".write(toFile: full.folder, atomically: true, encoding: .utf8)
        let none = await full.say("Which beans?")
        check(none == nil && full.state.terminals.chats.isEmpty && full.state.loose.refusal?.reason.hasPrefix("A file is in its place") == true && full.state.starts
              && full.state.draft?.conversation?.draft == "Which beans?", "A folder that can't be made is said as the first chat begins, and the words stay")
        try fm.removeItem(atPath: full.folder)
        let then = await full.say()
        check(then != nil && full.state.loose.refusal == nil, "Once it can be, the page comes, a chat begins there and the banner goes")
        await full.end()
    }

    /// Each way in shows the page and begins no chat: the command, the menu bar's item, New Chat of the row, of
    /// the page and of a chat there, and Return on the row.
    private static func looseAsks(_ root: URL) async throws {
        let mac = try LooseMac(root, "asks", installed: ["claude", "pi", "openclaw"], projects: ["shop"]), state = mac.state
        try state.store.record(mac.path("shop"), time: 100, limit: 20)
        state.reload()
        await mac.ready()
        let row = Project(path: mac.folder), menu = MenuBarItem(state: state, place: { nil })
        menu.actions.newChat = { state.chatWithoutProject() }
        func comes(_ from: String, _ way: () -> Void) async {
            let before = state.terminals.chats.count
            state.drafts.focus = nil
            way()
            let there = await soon { mac.asks && !state.loose.starting && state.drafts.focus == mac.folder }
            await state.settled()
            check(there && state.terminals.chats.count == before && !state.launching && state.notice.isEmpty,
                  "\(from): the page, with the keyboard for its field and no chat: \(state.path == mac.folder) \(state.terminals.chats.count - before) \(state.drafts.focus ?? "-") \(state.notice)")
        }
        func away() async { state.select(Project(path: mac.path("shop"))); await state.settled() }
        await comes("New Chat Without a Project") { state.perform(.looseChat) }
        check(state.tool == "pi" && state.chosen?.id == large && state.store.harnesses().isEmpty && state.store.assignments().isEmpty && !fm.fileExists(atPath: mac.folder),
              "From a project with Claude Code it names Pi and the loaded model, and writes nothing down before the first chat: \(state.tool) \(state.chosen?.id ?? "-")")
        await away()
        await comes("New Chat Without a Project") { state.chatWithoutProject() }
        await comes("The same on the page itself") { state.chatWithoutProject() }
        await comes("New Chat on the page") { state.perform(.newChat) }
        await comes("Return on its row") { state.launch("new") }
        await away()
        await comes("New Chat of its row") { state.newChat(in: row) }
        await away()
        await comes("New Chat in the menu bar") {
            if let entry = menu.entries().first(where: { $0.title == "New Chat" }), let action = entry.action { _ = (entry.target as? NSObject)?.perform(action, with: entry) }
        }
        state.settleDraft()
        state.draft?.conversation?.draft = "Half a thought"
        await comes("With something written there") { state.chatWithoutProject() }
        check(state.draft?.conversation?.draft == "Half a thought", "and what was written is still there")
        guard let chat = await mac.enter() else { return check(false, "A chat there") }
        check(state.terminals.shown === chat, "Return begins it")
        await comes("New Chat in a chat of it") { state.perform(.newChat) }
        check(state.terminals.chats.contains { $0 === chat }, "and that chat stays")
        await mac.end()

        // Where new chats begin in a terminal the page has its field too. A harness that takes no words has a button there that
        // opens its terminal, where they are written.
        state.pickHarness("claude")
        await state.settled()
        state.setNewChats(.terminal)
        await state.settled()
        await comes("With chats that begin in a terminal") { state.perform(.newChat) }
        state.pickHarness("openclaw")
        await state.settled()
        let count = state.terminals.chats.count
        await comes("With a harness that takes no words") { state.perform(.newChat) }
        state.beginInTerminal()
        check(await soon { state.terminals.chats.count == count + 1 } && state.terminals.shown?.tool == "openclaw", "Open in Terminal on the page opens OpenClaw's: \(state.notice)")
        await mac.end()

        // Words that were written before the engine had said what there is go along to the harness and the model chosen then.
        let late = try LooseMac(root, "asks-late", installed: ["claude", "pi"], projects: ["shop"], catalog: .checking)
        try late.state.store.record(late.path("shop"), time: 100, limit: 20)
        late.state.reload()
        late.state.setNewChats(.chat)
        await late.state.settled()
        let answer = (try? Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)) ?? Catalog(state: .invalid)
        late.state.loose.patience = .seconds(5)
        late.state.catalog = Catalog(state: .checking)
        let opening = Task { await late.state.openLoose() }
        _ = await soon { late.asks }
        late.state.settleDraft()
        late.state.draft?.conversation?.draft = "Which beans?"
        check(late.asks && !late.state.looseUnsettled, "While the engine is asked the page is there to be written on")
        await late.state.survey()
        late.state.catalog = answer
        check(late.state.looseUnsettled, "Then its first choices are due")
        await opening.value
        await late.state.settled()
        late.state.settleDraft()
        check(late.state.tool == "pi" && late.state.draft?.tool == "pi" && late.state.draft?.conversation?.draft == "Which beans?" && !late.state.looseUnsettled,
              "and the words go along to them: \(late.state.tool) \(late.state.draft?.conversation?.draft ?? "-")")
        await late.end()
    }

    /// The first message of the small window.
    private static func looseWords(_ root: URL) async throws {
        let mac = try LooseMac(root, "words", installed: ["pi", "openclaw"])
        await mac.ready()
        mac.state.setNewChats(.terminal)
        await mac.state.settled()
        let file = mac.root.appendingPathComponent("beans.txt")
        try "Yirgacheffe".write(to: file, atomically: true, encoding: .utf8)
        let words = LooseWords(text: "What goes well with a light roast?", attachments: [ChatAttachment(path: file.path, kind: .file)])
        let (chat, took) = await mac.start(words)
        let engine = mac.engines.last
        let sent = await soon { await engine?.asked.contains("send " + words.text) == true }
        let users = chat?.conversation?.transcript.turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message } else { nil } } ?? []
        check(took && sent && chat?.surface == .chat && chat?.conversation?.draft == "", "The small window's words are the new chat's first message, in the Chat view wherever new chats begin")
        let whole = await soon { chat?.conversation?.transcript.turns.flatMap(\.items).contains { if case .user(let message) = $0.content { message.attachments.map(\.path) == [mac.folder + "/beans.txt"] } else { false } } == true }
        check(whole && users.count <= 1 && mac.engines.count == 1 && text(file) == "Yirgacheffe" && text(URL(fileURLWithPath: mac.folder + "/beans.txt")) == "Yirgacheffe",
              "with its files, once: the chats are kept to their folder, so the file is copied into it")
        await mac.end()
        // Two at once, while the engine is still being asked: one has its words, and the other keeps them.
        let working = mac.state.catalog, count = mac.engines.count
        mac.state.catalog = Catalog(state: .checking)
        async let one = mac.start(LooseWords(text: "One"))
        async let two = mac.start(LooseWords(text: "Two"))
        _ = await soon { mac.state.terminals.shownID == nil && LooseChats.is(mac.state.path) }
        mac.state.catalog = working
        let took2 = await [one.took, two.took]
        _ = await soon { await mac.engines.last?.asked.contains { $0.hasPrefix("send") } == true }
        let asked = await mac.engines.last?.asked.filter { $0.hasPrefix("send") } ?? []
        check(took2.filter { $0 }.count == 1 && asked.count == 1 && mac.engines.count == count + 1, "Asked for twice before the engine answers, one chat starts with one message: \(took2) \(asked) \(mac.state.notice)")
        await mac.end()

        mac.state.pickHarness("openclaw")
        await mac.state.settled()
        let (terminal, kept) = await mac.start(words)
        check(terminal?.surface == .terminal && !kept && mac.state.notice.hasPrefix("OpenClaw has no Chat view."), "A harness without a Chat view starts in its terminal, and nothing is typed there")
        await mac.end()
        mac.state.setChatPlace(.terminal)
        await mac.state.settled()
        let (away, _) = await mac.start(words)
        check(away == nil && mac.state.notice.contains("Choose This Window for chats first"), "With chats in Terminal the words stay where they are, and nothing is handed over")
    }

    // MARK: Going on

    private static func looseGoesOn(_ root: URL) async throws {
        let mac = try LooseMac(root, "goes-on", installed: ["pi", "claude", "openclaw"], projects: ["coffee-store", "site", "elsewhere/site"])
        let shop = mac.path("coffee-store")
        try mac.state.store.record(mac.path("site"), time: 100, limit: 20)
        try mac.state.store.record(mac.path("gone"), time: 300, limit: 20)
        try mac.state.store.record(shop, time: 200, limit: 20)
        try mac.state.store.assign(shop, harness: "claude")
        try mac.state.store.assign(shop, model: medium)
        mac.state.reload()
        await mac.ready()
        let (started, _) = await mac.start(LooseWords(text: "Plan a tasting night"))
        guard let chat = started, let conversation = chat.conversation, let engine = mac.engines.last else { return check(false, "A chat to go on from") }
        // At work, and with the person's message in it: before that there is nothing to sum up.
        _ = await soon { conversation.busy && conversation.turns.contains { !$0.items.isEmpty } }
        check(mac.state.goOnRefusal(chat) == "Go On in a Project works when the chat is idle.", "While it works the chat can't go on elsewhere")
        try "the plan".write(toFile: mac.folder + "/tasting-plan.md", atomically: true, encoding: .utf8)
        try "new".write(toFile: mac.folder + "/notes.md", atomically: true, encoding: .utf8)
        try "the shop's".write(toFile: shop + "/notes.md", atomically: true, encoding: .utf8)
        func wrote(_ name: String, _ lines: Int) -> DiffModel { DiffModel.writing(String(repeating: "line\n", count: lines), path: mac.folder + "/" + name) }
        await engine.say(.toolStarted(id: "w1", name: "write", kind: .edit, title: "tasting-plan.md"),
                         .toolUpdated(id: "w1", ChatToolUpdate(status: .done, diffs: [wrote("tasting-plan.md", 84), wrote("notes.md", 12)])),
                         .textDelta(id: "a1", "The plan is written."), .turnEnded(.endTurn, usage: nil))
        _ = await soon { !conversation.busy }
        mac.state.askGoOn(chat)
        guard let editor = mac.state.loose.going else { return check(false, "The sheet comes up: \(mac.state.notice)") }
        await editor.settled()
        check(editor.projects.map(\.path) == [shop, mac.path("site")] && editor.project == shop, "The sheet lists the projects that are there, the last used first, without Chats: \(editor.projects.map(\.name))")
        check(editor.files.map(\.name) == ["tasting-plan.md", "notes.md"] && editor.files.map(\.added) == [84, 12] && editor.ticked.map(\.name) == ["tasting-plan.md"] && editor.left == ["notes.md": .taken],
              "and the files the chat made, ticked but for a name the project has")
        editor.pick(mac.folder)
        check(editor.project == shop && editor.problem == "This is the folder the chat is in. Choose another.", "The chats' own folder is no project to go on in")
        editor.pick(mac.path("elsewhere/site"))
        await editor.settled()
        check(editor.ticked.count == 2 && editor.projects.first.map(editor.title) == "site (\(shortened(mac.path("elsewhere"))))" && editor.title(Project(path: shop)) == "coffee-store" && editor.problem == nil,
              "Another folder joins the list, with where it is when its name is there twice, and its own names are looked at")
        editor.pick(shop)
        await editor.settled()

        // Something in the way: the old chat shows again, and nothing was copied.
        mac.installed.set(["openclaw"])
        await mac.state.survey()
        let why = await mac.state.goOn(chat, in: shop, files: editor.ticked)
        check(why == "Claude Code is not installed." && mac.state.terminals.shown === chat && !fm.fileExists(atPath: shop + "/tasting-plan.md"), "What keeps it from going on is said, over the chat as it was: \(why ?? "-")")
        mac.installed.set(["pi", "claude"])
        await mac.state.survey()
        await mac.state.settled()
        let count = mac.state.terminals.chats.count
        mac.state.network.set(chat.id, NetSwitches(blocked: false, quiet: true))
        let done = await mac.state.goOn(chat, in: shop, files: editor.ticked)
        guard done == nil, let next = mac.state.terminals.chats.last, next !== chat, let there = next.conversation else { return check(false, "It goes on: \(done ?? "-")") }
        check(next.folder == shop && next.tool == "claude" && next.model == medium && next.surface == .chat && mac.state.terminals.shown === next && mac.state.terminals.chats.count == count + 1,
              "A new chat opens in the project, with its harness and model")
        check(there.draft.contains("“Plan a tasting night”") && there.draft.contains("copied into this folder: tasting-plan.md.\nNot copied: notes.md.") && there.draft.contains("> The plan is written.")
              && there.items.isEmpty && there.queued.isEmpty, "with the summary in its composer, not sent: \(there.draft)")
        check(text(URL(fileURLWithPath: shop + "/tasting-plan.md")) == "the plan" && text(URL(fileURLWithPath: shop + "/notes.md")) == "the shop's"
              && text(URL(fileURLWithPath: mac.folder + "/notes.md")) == "new", "The file is copied, the shop's own stays, and so do the chat's")
        check(mac.state.network.switches(of: next.id) == NetSwitches(blocked: false, quiet: true), "Quiet and Block Internet go along")
        check(chat.conversation === conversation && mac.state.terminals.chats.contains { $0 === chat } && mac.state.loose.went[chat.id]?.name == "coffee-store", "The first chat stays, and says where it went on")
        if let place = mac.state.loose.went[chat.id] {
            mac.state.show(chat)
            mac.state.showWent(place)
            check(mac.state.terminals.shown === next, "Show shows the chat there")
        }
        check(mac.state.store.harnesses()[shop] == "claude" && mac.state.store.assignments()[shop] == medium && mac.state.uses[mac.path("site")] == nil, "No project's rows were changed")
        await mac.end()
    }

    /// What the person gave the chat goes along as well, and Go On in a Project… stands on the newest card alone.
    private static func looseGiven(_ root: URL) async throws {
        let mac = try LooseMac(root, "given", installed: ["pi", "claude"], projects: ["shop"]), state = mac.state, shop = mac.path("shop")
        try state.store.record(shop, time: 100, limit: 20)
        try state.store.assign(shop, harness: "claude")
        try state.store.assign(shop, model: medium)
        state.reload()
        await mac.ready()
        let desk = mac.root.appendingPathComponent("Desktop")
        try fm.createDirectory(at: desk, withIntermediateDirectories: true)
        for (name, words) in ["beans.txt": "Yirgacheffe", "shot.png": "a picture", "notes.md": "mine"] { try words.write(to: desk.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        try "the shop's".write(toFile: shop + "/notes.md", atomically: true, encoding: .utf8)
        let (started, _) = await mac.start(LooseWords(text: "What goes with these?", attachments: [
            ChatAttachment(path: desk.path + "/beans.txt", kind: .file), ChatAttachment(path: desk.path + "/shot.png", kind: .image), ChatAttachment(path: desk.path + "/notes.md", kind: .file)]))
        guard let chat = started, let conversation = chat.conversation, let engine = mac.engines.last else { return check(false, "A chat with files") }
        _ = await soon { conversation.turns.contains { !$0.items.isEmpty } }
        func wrote(_ name: String) -> DiffModel { DiffModel.writing("line\n", path: mac.folder + "/" + name) }
        func ends(_ id: String, _ name: String) async throws {
            try "the \(id)".write(toFile: mac.folder + "/" + name, atomically: true, encoding: .utf8)
            await engine.say(.toolStarted(id: id, name: "write", kind: .edit, title: name), .toolUpdated(id: id, ChatToolUpdate(status: .done, diffs: [wrote(name)])),
                             .textDelta(id: "a" + id, "Done."), .turnEnded(.endTurn, usage: nil))
            _ = await soon { !conversation.busy }
        }
        try await ends("first", "plan.md")
        state.askGoOn(chat)
        guard let editor = state.loose.going else { return check(false, "The sheet comes up: \(state.notice)") }
        await editor.settled()
        check(editor.files.map(\.name) == ["plan.md", "beans.txt", "shot.png", "notes.md"] && editor.files.map(\.given) == [false, true, true, true],
              "Copy Along has what the chat made, and what the person gave it: \(editor.files.map(\.name))")
        check(editor.files.map { $0.source != nil } == [false, false, true, false] && editor.left == ["notes.md": .taken] && editor.ticked.map(\.name) == ["plan.md", "beans.txt", "shot.png"],
              "the copies from the chats' folder, a picture that went inside the message from where it is, and none whose name is taken: \(editor.left)")
        let done = await state.goOn(chat, in: shop, files: editor.ticked)
        check(done == nil && text(URL(fileURLWithPath: shop + "/beans.txt")) == "Yirgacheffe" && text(URL(fileURLWithPath: shop + "/shot.png")) == "a picture"
              && text(URL(fileURLWithPath: shop + "/notes.md")) == "the shop's" && text(desk.appendingPathComponent("beans.txt")) == "Yirgacheffe",
              "They are in the project, whose own file stays, and the person's stay where they were: \(done ?? "")")
        check(state.terminals.chats.last?.conversation?.draft.contains("Not copied: notes.md.") == true, "and the summary names the one that isn't: \(state.terminals.chats.last?.conversation?.draft ?? "-")")
        state.loose.going = nil

        // A second turn that changes something, and a third that doesn't.
        state.show(chat)
        conversation.draft = "Another"
        try await conversation.submit()
        _ = await soon { conversation.busy }
        try await ends("second", "menu.md")
        conversation.draft = "Thanks"
        try await conversation.submit()
        _ = await soon { conversation.busy }
        await engine.say(.textDelta(id: "a3", "You're welcome."), .turnEnded(.endTurn, usage: nil))
        _ = await soon { !conversation.busy }
        let placed = ChatBlock.placed(conversation.turns, folder: mac.folder), cards = placed.compactMap { if case .changes(let turn, _) = $0.block { turn } else { nil } }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 1600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: conversation))
        enhancedAccessibility(true)
        var buttons = 0
        let there = await soon {
            window.contentView?.layoutSubtreeIfNeeded()
            let texts = elements(window).map(\.text)
            buttons = texts.filter { $0 == GoOnButton.title }.count
            return texts.contains { $0.contains("menu.md") || $0.contains("You're welcome.") } && buttons > 0
        }
        try await Task.sleep(for: .milliseconds(200))
        window.contentView?.layoutSubtreeIfNeeded()
        buttons = elements(window).filter { $0.text == GoOnButton.title }.count
        enhancedAccessibility(false)
        window.contentView = nil
        window.close()
        check(cards.count == 2 && ChatConversationView.changed(placed) == cards.last && there && buttons == 1, "Of two cards only the newest has Go On in a Project…: \(cards.count) cards, \(buttons) buttons")
        await mac.end()

        // What a message can name, and what of it is offered.
        let folder = mac.folder, kept = mac.root.appendingPathComponent("kept").path
        try fm.createDirectory(atPath: folder + "/drafts", withIntermediateDirectories: true)
        func turn(_ id: String, _ files: [ChatAttachment]) -> ChatTurn { ChatTurn(id: id, items: [ChatItem(id: "u" + id, content: .user(ChatUserMessage(text: "t", attachments: files)))]) }
        func file(_ path: String, _ kind: ChatAttachment.Kind = .file) -> ChatAttachment { ChatAttachment(path: path, kind: kind) }
        let turns = [turn("old", [file(folder + "/beans.txt"), file(desk.path + "/theirs.txt")]),
                     turn("new", [file(desk.path + "/beans.txt"), file(desk.path + "/shot.png", .image), file(kept + "/pasted.png", .image), file(desk.path + "/x.png", .element), file(folder + "/drafts"), file("")])]
        check(LooseChats.given(turns, sent: ["new"], in: folder, kept: kept).map { $0.name + ($0.source == nil ? "" : " from its place") } == ["beans.txt", "shot.png from its place"],
              "Offered are files in the chats' folder, and what was sent in this run: none that only the records name, no folder, no pasted picture, no element, and a name once: \(LooseChats.given(turns, sent: ["new"], in: folder, kept: kept).map(\.name))")
        // By the rules of a file that goes with a message.
        try "words".write(to: desk.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try "words".write(to: desk.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
        let key = Fence.home + "/.ssh/id_ed25519"
        let given = ["CLAUDE.md": desk.path + "/CLAUDE.md", ".hidden": desk.path + "/.hidden", "id_ed25519": key, "gone.txt": desk.path + "/gone.txt", "Desktop": desk.path, "shot.png": desk.path + "/shot.png"]
        let left = LooseCopy.look(given.keys.sorted(), from: folder, to: mac.root.path, given: given)
        check(left == ["CLAUDE.md": .runs, ".hidden": .runs, "id_ed25519": .key, "gone.txt": .gone, "Desktop": .taken] || left == ["CLAUDE.md": .runs, ".hidden": .runs, "id_ed25519": .key, "gone.txt": .gone, "Desktop": .unreadable],
              "Not one that a harness or a shell would run or follow, no key, no folder: \(left)")
        check(try LooseCopy.copy(given.keys.sorted(), from: folder, to: mac.path("shop"), given: given).copied == [], "and copying keeps to the same, where one is there already: \(left.count)")
    }

    // MARK: The shortcut

    private static func key(_ code: UInt16, _ held: NSEvent.ModifierFlags = [], _ characters: String = "", repeats: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: held, timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: repeats, keyCode: code)!
    }

    private static func looseShortcut() {
        let usual = QuickShortcut(code: 49, modifiers: [.control, .option])
        check(usual.written == "49 control option" && QuickShortcut(written: usual.written + "\n") == usual && usual.sound, "A shortcut is kept as its key and modifiers")
        check(["", "49", "49 shift", "control 49", "49 hyper", "49 control control", "999 control", "55 command", "-1 control", "49 Control"].allSatisfy { QuickShortcut(written: $0) == nil },
              "Anything the app could not have written, or that has none of ⌃, ⌥ and ⌘, is none")
        let all: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        check(QuickShortcut(code: 6, modifiers: [.command, .capsLock, .function, .numericPad]).modifiers == .command && QuickShortcut(code: 6, modifiers: all).carbon == UInt32(cmdKey | optionKey | controlKey | shiftKey)
              && QuickShortcut(code: 6, carbon: UInt32(controlKey | shiftKey)) == QuickShortcut(code: 6, modifiers: [.control, .shift]), "Caps Lock is no part of it, and macOS gets the modifiers in its own way")
        guard let us = KeyboardLayout.named("com.apple.keylayout.US"), let slovenian = KeyboardLayout.named("com.apple.keylayout.Slovenian"),
              let german = KeyboardLayout.named("com.apple.keylayout.German"), let russian = KeyboardLayout.named("com.apple.keylayout.Russian") else {
            return check(false, "macOS has the layouts of the checks")
        }
        let undo = QuickShortcut(code: 6, modifiers: [.command, .shift])
        check(undo.label(us) == "⇧⌘Z" && undo.label(german) == "⇧⌘Y" && QuickShortcut(code: 41, modifiers: .control).label(us) == "⌃;" && QuickShortcut(code: 41, modifiers: .control).label(slovenian) == "⌃Č"
              && usual.label(slovenian) == "⌃⌥Space" && QuickShortcut(code: 96, modifiers: all).label(us) == "⌃⌥⇧⌘F5" && QuickShortcut(code: 83, modifiers: .control).label(us) == "⌃Keypad 1",
              "The same key is called by its letter in the layout: \(undo.label(us)) and \(undo.label(german)), \(QuickShortcut(code: 41, modifiers: .control).label(slovenian))")

        // The app's own menus.
        let menu = MainMenu.make(target: NSObject(), action: #selector(NSText.copy(_:))).bar
        func own(_ code: UInt16, _ held: NSEvent.ModifierFlags, _ layout: KeyboardLayout) -> String? { QuickShortcut(code: code, modifiers: held).item(in: menu, layout)?.title }
        check(own(45, .command, us) == "New Chat" && own(45, [.command, .shift], us) == "Continue Last Chat" && own(8, .command, us) == "Copy" && own(12, .command, us) == "Quit \(appName)"
              && own(125, [.command, .option], us) == "Show Next Chat" && own(24, [.command, .shift], us) == "Bigger" && own(49, [.control, .option], us) == nil && own(45, [.control, .option], us) == nil,
              "A key that a menu of the app has is known, with ⇧ and the arrows too")
        check(own(6, .command, us) == "Undo" && own(6, .command, german) == nil && own(16, .command, german) == "Undo" && own(6, .command, slovenian) == "Undo", "by its letter: in a German layout Undo is on another key")
        check(own(13, .command, russian) == "Close Window" || own(13, .command, russian) == "Close Chat", "and in a layout without Latin letters by the one it types with ⌘")

        let list: [[String: Any]] = [
            ["kHISymbolicHotKeyEnabled": true, "kHISymbolicHotKeyCode": 49, "kHISymbolicHotKeyModifiers": cmdKey],
            ["kHISymbolicHotKeyEnabled": false, "kHISymbolicHotKeyCode": 49, "kHISymbolicHotKeyModifiers": controlKey],
            ["kHISymbolicHotKeyEnabled": true, "kHISymbolicHotKeyCode": 65535, "kHISymbolicHotKeyModifiers": 0], ["kHISymbolicHotKeyEnabled": true],
        ]
        check(HotKey.read(system: list) == [QuickShortcut(code: 49, modifiers: .command)], "Of the system's shortcuts those that are on count")
    }

    /// macOS, for the keeper: what it was asked, and which keys other programs have.
    @MainActor private final class LooseKeys {
        var log: [String] = [], held: QuickShortcut?
        var others: Set<QuickShortcut> = [], denied: Set<QuickShortcut> = [], system: Set<QuickShortcut> = []
        var listening = false, layout: KeyboardLayout?
        lazy var port = ShortcutPort(take: { [unowned self] shortcut, alone in
            log.append((alone ? "try " : "take ") + shortcut.written)
            if denied.contains(shortcut) { return OSStatus(eventInternalErr) }
            if alone, others.contains(shortcut) { return OSStatus(eventHotKeyExistsErr) }
            check(held == nil, "One shortcut at a time is asked for")
            held = shortcut
            return noErr
        }, release: { [unowned self] in held = nil }, system: { [unowned self] in system }, menu: { MainMenu.make(target: NSObject(), action: #selector(NSText.copy(_:))).bar },
        layout: { [unowned self] in layout ?? .current }, listen: { [unowned self] _, _ in listening = true; return { self.listening = false } })
    }

    private static func looseKeeper(_ root: URL) throws {
        let folder = root.appendingPathComponent("keeper"), store = Store(folder), keys = LooseKeys()
        keys.layout = .named("com.apple.keylayout.US")
        let keeper = ShortcutKeeper(store: store, port: keys.port)
        keeper.retry()
        check(keeper.shortcut == nil && keeper.value == "None" && keeper.detail == "Opens a small window for a new chat, from any app." && keys.log.isEmpty && !fm.fileExists(atPath: folder.path),
              "There is no shortcut until the person records one, and macOS is asked for none")

        let usual = QuickShortcut(code: 49, modifiers: [.control, .option])
        check(!keeper.type(key(0, .command)), "Keys pressed while nothing is recorded are not the recorder's")
        keeper.record()
        check(keeper.recording && keys.listening && keeper.value == "Press the keys", "Record… waits for the keys")
        check(keeper.type(key(0)) && keeper.fault == .bare && keeper.recording && keys.log.isEmpty, "A letter alone is not taken, and it goes on waiting")
        check(keeper.type(key(0, .shift)) && keeper.fault == .bare && keeper.type(key(49, [.control, .option], repeats: true)) && keeper.recording, "nor one with ⇧ alone, nor a key held from before")
        check(keeper.type(key(49, [.control, .option])) && !keeper.recording && !keys.listening && keeper.live && keeper.fault == nil && keeper.value == "⌃⌥Space",
              "⌃⌥Space is taken: \(keeper.value)")
        check(keys.log == ["try 49 control option", "take 49 control option"] && keys.held == usual && store.shortcut == usual, "First alone, to hear whether another program has it, then as every app has its own, and it is kept")

        // Ones that somebody has.
        let space = QuickShortcut(code: 49, modifiers: .control), other = QuickShortcut(code: 0, modifiers: [.control, .option]), denied = QuickShortcut(code: 1, modifiers: .option)
        keys.system = [space]; keys.others = [other]; keys.denied = [denied]
        for (next, words) in [(space, "Another program uses ⌃Space. Choose another."), (other, "Another program uses ⌃⌥A. Choose another."), (denied, "macOS did not give this shortcut to \(appName). Choose another."),
                              (QuickShortcut(code: 45, modifiers: .command), "\(appName) uses ⌘N itself. Choose another."), (QuickShortcut(code: 48, modifiers: .command), "Another program uses ⌘⇥. Choose another.")] {
            keeper.record()
            _ = keeper.type(key(next.code, next.modifiers))
            check(!keeper.recording && keeper.detail == words && keeper.value == "⌃⌥Space" && keys.held == usual && store.shortcut == usual, "The one there was stays, and the row says: \(keeper.detail)")
        }
        keeper.record()
        check(keys.held == nil && keeper.type(key(49, [.control, .option])) && keys.held == usual && keeper.fault == nil, "The same keys can be recorded again: meanwhile they open nothing")
        keeper.record()
        check(keeper.type(key(53)) && !keeper.recording && keys.held == usual && keeper.live && keeper.fault == nil, "Esc leaves it as it was")

        // What it is called follows the layout, and the keys stay.
        keeper.set(QuickShortcut(code: 41, modifiers: [.control, .option]))
        let before = keeper.value, asked = keys.log.count
        keys.layout = .named("com.apple.keylayout.Slovenian")
        keeper.layoutChanged()
        check(before == "⌃⌥;" && keeper.value == "⌃⌥Č" && keys.log.count == asked && store.shortcut?.code == 41, "With another keyboard layout the same key has another name")

        // The next start, with another program that has it by then.
        keys.others = [QuickShortcut(code: 41, modifiers: [.control, .option])]
        keys.held = nil
        let later = ShortcutKeeper(store: store, port: keys.port)
        later.retry()
        check(!later.live && later.value == "None" && later.detail == "Another program uses ⌃⌥Č. Choose another." && later.shortcut != nil && store.shortcut != nil, "Taken when the app starts, it says so and is not forgotten")
        keys.others = []
        later.retry()
        check(later.live && later.value == "⌃⌥Č" && later.fault == nil, "Once the other program has gone it is taken")

        // ⌥ with a letter is taken, with a word about the sign it types.
        let at = QuickShortcut(code: 9, modifiers: .option)
        later.set(at)
        let sign = at.types(keys.layout!) ?? ""
        check(later.live && later.fault == nil && !sign.isEmpty && later.detail == "⌥V types \(sign) on this keyboard. As the shortcut it no longer does, in any app.", "⌥ with a letter is taken, and the row says which sign it types: \(later.detail)")
        check([QuickShortcut(code: 49, modifiers: .option), QuickShortcut(code: 9, modifiers: [.option, .control]), QuickShortcut(code: 96, modifiers: .option)].allSatisfy { $0.types(keys.layout!) == nil },
              "⌥Space, ⌥F5 and ⌃⌥V type nothing that would be missed")
        later.set(QuickShortcut(code: 41, modifiers: [.control, .option]))

        // A settings folder that can't be written.
        chmod(folder.path, 0o500)
        later.set(usual)
        check(later.fault == .unsaved && later.shortcut?.code == 41 && keys.held?.code == 41, "One that can't be saved is not taken")
        chmod(folder.path, 0o700)
        later.record()
        check(later.type(key(51)) && later.shortcut == nil && later.value == "None" && later.fault == nil && keys.held == nil && store.shortcut == nil && !later.recording, "Delete sets it to None")
        try "49 control option; rm".write(to: store.file("shortcut"), atomically: true, encoding: .utf8)
        check(ShortcutKeeper(store: store, port: keys.port).shortcut == nil, "A file with anything else in it is none")
    }

    // MARK: The small window

    private static func looseWindow(_ root: URL) async throws {
        let panel = QuickPanel()
        check(panel.styleMask.contains(.nonactivatingPanel) && panel.canBecomeKey && !panel.canBecomeMain && !panel.becomesKeyOnlyIfNeeded, "The small window takes the keyboard and not the app forward")
        check(panel.level == .floating && !panel.hidesOnDeactivate && !panel.canHide && !panel.isReleasedWhenClosed
              && panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]), "It is over every app, on every space and over a full screen, also while the app is hidden")
        guard let us = KeyboardLayout.named("com.apple.keylayout.US") else { return check(false, "The US layout") }
        let menu = MainMenu.make(target: NSObject(), action: #selector(AppDelegate.run(_:))).bar
        func answer(_ code: UInt16, _ held: NSEvent.ModifierFlags) -> QuickPanel.Answer { QuickPanel.answer(key(code, held), menu: menu, us) }
        check(answer(9, .command) == .edit(#selector(NSText.paste(_:))) && answer(0, .command) == .edit(#selector(NSText.selectAll(_:))) && answer(6, [.command, .shift]) == .edit(Selector(("redo:"))),
              "The Edit menu's keys are its own")
        check(answer(13, .command) == .close && answer(12, .command) == .swallow && answer(45, .command) == .swallow && answer(43, .command) == .swallow,
              "⌘W closes it, and no key of the main window's menus reaches a chat there")
        check(answer(123, .command) == .pass && answer(0, []) == .pass && answer(0, .control) == .pass && answer(36, .command) == .pass && answer(51, .option) == .pass, "Keys that move in the text stay the text's")

        let screen = NSRect(x: 100, y: 50, width: 1500, height: 900), place = QuickChatWindow.frame(CGSize(width: 430, height: 80), in: screen)
        check(place.midX == screen.midX && place.midY == screen.maxY - 150 && QuickChatWindow.grown(place, to: 200).maxY == place.maxY && QuickChatWindow.grown(place, to: 200).height == 200
              && QuickChatWindow.frame(CGSize(width: 430, height: 400), in: screen).maxY == screen.maxY, "It opens in the middle of the upper third, never over the top, and grows downwards")

        let mac = try LooseMac(root, "window", installed: ["pi", "claude"], projects: ["shop"])
        try mac.state.store.record(mac.path("shop"), time: 100, limit: 20)
        mac.state.reload()
        await mac.ready()
        let window = QuickChatWindow(state: mac.state), quick = window.chat
        var puts = 0, summons = 0, held = false
        window.put = { _ in puts += 1 }
        window.visible = { screen }
        window.held = { held }
        quick.summon = { summons += 1 }
        held = true
        window.toggle()
        check(!window.shown && puts == 0, "While a question of the app's is up the shortcut does nothing")
        held = false
        window.toggle()
        check(window.shown && puts == 1 && summons == 0 && quick.harness == "Pi" && quick.model == large && mac.state.path == mac.path("shop") && !fm.fileExists(atPath: mac.folder),
              "The shortcut opens it, saying what a chat would run on, and nothing else happens: \(quick.harness) \(quick.model)")
        check(abs((window.panel?.frame.midY ?? 0) - (screen.maxY - 150)) < 1 && window.panel?.isVisible == false, "The checks' window is not on the screen")
        window.toggle()
        check(window.shown && puts == 2, "Pressed again without the keyboard it takes it back")
        quick.composer.draft = "What goes well"
        window.panel?.cancelOperation(nil)
        check(!window.shown && summons == 0, "Esc closes it, and the main window stays where it is")
        window.toggle()
        check(quick.composer.draft == "What goes well", "What was written is there the next time")
        let field = NSTextView()
        window.panel?.contentView?.addSubview(field)
        field.string = "What goes well"
        window.panel?.makeFirstResponder(field)
        field.selectAll(nil)
        QuickChatView.toEnd(in: window.panel)
        let end = field.selectedRange()
        field.setSelectedRange(NSRange(location: 2, length: 3))
        QuickChatView.toEnd(in: window.panel)
        check(end == NSRange(location: 14, length: 0) && field.selectedRange() == NSRange(location: 2, length: 3), "and the next letter goes after it, not in its place")
        field.removeFromSuperview()

        // Nothing starts: the words stay.
        let working = mac.state.catalog
        // Also when it is asked again, as it is at once: an answer would take the words back that say why.
        mac.off.set(true)
        mac.state.catalog = Catalog(state: .offline)
        quick.send()
        check(await soon { !quick.sending } && !window.shown && summons == 1 && quick.composer.draft == "What goes well" && mac.state.terminals.chats.isEmpty && !mac.state.notice.isEmpty,
              "With the engine off, Return shows the main window, which says why, and the words are kept: \(mac.state.notice)")
        mac.off.set(false)
        await mac.state.settled()
        mac.state.catalog = working
        mac.state.notice = ""
        window.toggle()
        quick.composer.draft = "What goes well with a light roast?\n"
        quick.send()
        quick.send()
        check(await soon { !quick.sending } && summons == 2 && !window.shown && quick.empty && mac.state.terminals.chats.count == 1 && mac.state.terminals.shown?.folder == mac.folder,
              "Return closes it and shows the new chat in the main window, once: \(mac.state.notice)")
        let engine = mac.engines.last
        check(await soon { await engine?.asked.contains("send What goes well with a light roast?") == true }, "The chat has the words")
        quick.composer.draft = " \n"
        quick.send()
        check(!quick.sending && summons == 2, "Nothing written sends nothing")

        // Files, and another harness meanwhile.
        let notes = mac.root.appendingPathComponent("notes.txt")
        try "notes".write(to: notes, atomically: true, encoding: .utf8)
        quick.askFiles = { $0([notes]) }
        quick.add()
        check(await soon { quick.composer.attachments.map(\.path) == [notes.path] }, "Files can be added")
        mac.state.pickHarness("claude")
        await mac.state.settled()
        window.toggle()
        check(quick.harness == "Claude Code" && quick.composer.harness == "claude" && quick.composer.attachments.count == 1 && quick.composer.draft == " \n", "The next time it says the harness of the row, and keeps what it holds")
        window.close()
        await mac.end()
    }
    // MARK: Files from elsewhere

    private static func looseBrings(_ root: URL) throws {
        let base = root.appendingPathComponent("brings"), chats = base.appendingPathComponent("Chats"), desk = base.appendingPathComponent("Desktop"), secret = base.appendingPathComponent("secret")
        for folder in [chats, desk, secret] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        func bring(_ name: String, known: LooseFiles.Copy? = nil) -> Result<LooseFiles.Copy, LooseFiles.Refusal> {
            do { return .success(try LooseFiles.bring(desk.appendingPathComponent(name).path, named: name, into: chats.path, known: known)) } catch { return .failure(error) }
        }
        func made(_ name: String, known: LooseFiles.Copy? = nil) -> String? { if case .success(let copy) = bring(name, known: known) { copy.name } else { nil } }
        func refused(_ name: String) -> String? { if case .failure(let why) = bring(name) { why.words } else { nil } }
        try put("mine", desk.appendingPathComponent("beans.txt"))
        setxattr(desk.path + "/beans.txt", "com.apple.quarantine", "0081;0;Safari;", 14, 0, 0)
        guard case .success(let first) = bring("beans.txt") else { return check(false, "A file is copied") }
        check(first.name == "beans.txt" && text(chats.appendingPathComponent("beans.txt")) == "mine" && text(desk.appendingPathComponent("beans.txt")) == "mine" && mode(first.path) == 0o644,
              "A file is copied into the folder, and the person's own stays")
        check(getxattr(first.path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "That it came from the internet stays with the copy")
        check(made("beans.txt", known: first) == "beans.txt" && picture(chats).count == 1, "Sent again unchanged, the same copy goes")
        try put("another", chats.appendingPathComponent("beans.txt"))
        check(made("beans.txt", known: first) == "beans 2.txt" && text(chats.appendingPathComponent("beans.txt")) == "another", "A copy the harness has changed is not written over: the next has a name of its own")
        symlink(secret.path + "/not-there", chats.path + "/plan.md")
        try put("plan", desk.appendingPathComponent("plan.md"))
        check(made("plan.md") == "plan 2.md" && picture(secret).isEmpty, "A link in the way is not written through")
        try put("BEANS", desk.appendingPathComponent("more/BEANS.TXT"))
        check((try? LooseFiles.bring(desk.path + "/more/BEANS.TXT", named: "BEANS.TXT", into: chats.path))?.name == "BEANS 3.TXT", "A name is taken whatever its case")

        // Names that a harness, git or a shell would make something of.
        for (name, copy) in [(".mcp.json", "mcp.json"), (".envrc", "envrc"), ("opencode.json", "opencode 2.json"), ("CLAUDE.md", "CLAUDE 2.md"), ("AGENTS.md", "AGENTS 2.md"), (".env", "env")] {
            try put("read me", desk.appendingPathComponent(name))
            let name2 = made(name)
            check(name2 == copy, "\(name) is there to be read, not to be run or followed: \(name2 ?? "-")")
        }
        check(LooseFiles.names("a/b:c\n.txt").first == "a-b-c-.txt" && LooseFiles.names("...").first == "File" && LooseFiles.names("a.tar.gz")[1] == "a.tar 2.gz"
              && LooseFiles.names(String(repeating: "č", count: 300) + ".md").allSatisfy { $0.utf8.count < 256 && $0.hasSuffix(".md") }, "Every name is one the disk and Finder show")

        // What can't be copied.
        try fm.createDirectory(at: desk.appendingPathComponent("src"), withIntermediateDirectories: true)
        mkfifo(desk.path + "/pipe", 0o600)
        try put("closed", desk.appendingPathComponent("closed.txt"))
        chmod(desk.path + "/closed.txt", 0)
        check(refused("src")?.contains("is a folder") == true && refused("gone.txt") == "gone.txt is no longer there." && refused("pipe") == "Can't read pipe." && refused("closed.txt") == "Can't read closed.txt.",
              "A folder, a pipe, a file that is gone and one that is closed say why")
        chmod(chats.path, 0o500)
        let before = picture(chats)
        check(refused("beans.txt")?.contains("could not be copied into this chat's folder. \(appName) may not write") == true && picture(chats) == before, "So does a folder that can't be written in")
        chmod(chats.path, 0o700)
        try put("locked", desk.appendingPathComponent("locked.txt"))
        chflags(desk.path + "/locked.txt", UInt32(UF_IMMUTABLE))
        let locked = made("locked.txt")
        chflags(desk.path + "/locked.txt", 0)
        check(locked == "locked.txt" && (try? "changed".write(toFile: chats.path + "/locked.txt", atomically: false, encoding: .utf8)) != nil, "The copy of a locked file can be changed")
        check(LooseFiles.words([("a.txt", "a.txt")]) == "a.txt was copied into this chat's folder." && LooseFiles.words([("a.txt", "a 2.txt")]) == "a.txt was copied into this chat's folder as “a 2.txt”."
              && LooseFiles.words([("a.txt", "a.txt"), ("b.txt", "b 2.txt")]) == "Copied into this chat's folder: a.txt, b.txt as “b 2.txt”.", "The chat says which name each has")
    }

    /// The same in a conversation: what the harness is given, and what the chat says.
    private static func looseAdds(_ root: URL) async throws {
        let base = root.appendingPathComponent("adds"), chats = base.appendingPathComponent("Chats"), desk = base.appendingPathComponent("Desktop")
        for folder in [chats, desk] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try put("mine", desk.appendingPathComponent("beans.txt"))
        try put("theirs", chats.appendingPathComponent("beans.txt"))
        try put("here", chats.appendingPathComponent("here.txt"))
        try put("png", desk.appendingPathComponent("label.png"))
        func file(_ name: String, in folder: URL) -> ChatAttachment { ChatAttachment(path: folder.appendingPathComponent(name).path, kind: name.hasSuffix("png") ? .image : .file) }
        func talk(_ harness: String, kept: Bool = true, tells: Bool = true, vision: ChatVision = .sees) -> (ChatSessionController, FakeChatEngine) {
            let engine = FakeChatEngine(harness: harness)
            let conversation = ChatSessionController(harness: harness, folder: chats.path, model: "m") { _ in engine }
            conversation.vision = vision
            conversation.keptTo = { kept ? KeptFiles(readable: [chats.path], into: chats.path, tells: tells) : nil }
            return (conversation, engine)
        }
        func sent(_ conversation: ChatSessionController) -> [[String]] {
            conversation.transcript.turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message.attachments.map(\.path) } else { nil } }
        }
        func names(_ conversation: ChatSessionController) -> [[String]] { sent(conversation).map { $0.map { ($0 as NSString).lastPathComponent } } }
        func notes(_ conversation: ChatSessionController) -> [String] { conversation.transcript.turns.flatMap(\.items).compactMap { if case .notice(let note) = $0.content { note.text } else { nil } } }
        let (claude, engine) = talk("claude")
        try await claude.send("Read these", attachments: [file("beans.txt", in: desk), file("here.txt", in: chats), file("label.png", in: desk)])
        check(await soon { notes(claude).count == 1 } && names(claude) == [["beans 2.txt", "here.txt", "label.png"]] && notes(claude) == ["beans.txt was copied into this chat's folder as “beans 2.txt”."],
              "In a kept chat a file from elsewhere goes by its copy, one that is there and a picture in the message as they are, and the chat says so: \(names(claude)) \(notes(claude))")
        check(text(chats.appendingPathComponent("beans 2.txt")) == "mine" && text(chats.appendingPathComponent("beans.txt")) == "theirs" && text(desk.appendingPathComponent("beans.txt")) == "mine" && !fm.fileExists(atPath: chats.path + "/label.png"),
              "Nothing is moved or written over")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await soon { claude.status == .idle }
        try await claude.send("Again", attachments: [file("beans.txt", in: desk)])
        check(await soon { names(claude).count == 2 } && names(claude).last == ["beans 2.txt"] && notes(claude).count == 1 && !fm.fileExists(atPath: chats.path + "/beans 3.txt"), "The second time the same copy goes, and nothing is said again")
        await claude.end()

        let (codex, _) = talk("codex"), (blind, _) = talk("pi", vision: .blind), (free, _) = talk("claude", kept: false), (quiet, _) = talk("claude", tells: false)
        try await codex.send("Look", attachments: [file("label.png", in: desk)])
        try await blind.send("Look", attachments: [file("label.png", in: desk)])
        try await free.send("Read", attachments: [file("beans.txt", in: desk)])
        try await quiet.send("Read", attachments: [file("beans.txt", in: desk)])
        _ = await soon { [codex, blind, free, quiet].allSatisfy { names($0).count == 1 } }
        check(names(codex) == [["label.png"]] && codex.copies.count == 1 && names(blind) == [["label 2.png"]], "A picture that the harness opens itself is copied: Codex's, and one the model can't see: \(names(codex)) \(names(blind))")
        check(free.copies.isEmpty && notes(free).isEmpty && sent(free) == [[desk.path + "/beans.txt"]], "A chat that is not kept reads the person's own file")
        check(names(quiet) == [["beans 3.txt"]] && notes(quiet).isEmpty, "Copies that go where the person doesn't look are not told of")
        for one in [codex, blind, free, quiet] { await one.end() }

        // A folder: the message comes back, with the reason.
        let (dropped, asked) = talk("pi")
        try fm.createDirectory(at: desk.appendingPathComponent("src"), withIntermediateDirectories: true)
        dropped.draft = "What is in here?"
        dropped.attachments = [ChatAttachment(path: desk.path + "/src", kind: .file)]
        var why = ""
        do { try await dropped.enter() } catch { why = chatWords(error) }
        check(why == "src is a folder, and this chat can read only its own. Open it as a project instead." && dropped.draft == "What is in here?" && dropped.attachments.count == 1, "A folder from elsewhere is not copied, and the message is back in the composer: \(why)")
        check(await !asked.asked.contains { $0.hasPrefix("send") }, "Nothing of it went")
        await dropped.end()
    }

    /// Keep to This Folder is on for the chats without a project, until the person says otherwise.
    private static func looseKept(_ root: URL) throws {
        let folder = root.appendingPathComponent("kept/Chats").path, other = root.appendingPathComponent("kept/shop").path
        setenv(LooseChats.variable, folder, 1)
        try LooseChats.prepare()
        try fm.createDirectory(atPath: other, withIntermediateDirectories: true)
        let store = Store(root.appendingPathComponent("kept/settings"))
        // One that needs no first start outside the fence, so that the answer is the same on every Mac.
        guard let able = Harness.known.map(\.id).first(where: { Fence.harnesses[$0]?.started.isEmpty == true && Fence.availability($0).ok }) else { return check(false, "A harness that can be kept") }
        try store.assign(folder, harness: able)
        check(store.fence(for: folder) == Fence.Setting(on: true) && !store.fence(for: other).on, "The chats without a project are kept to their folder from the start, asking as ever; a project is not (\(able))")
        try store.setFence(folder, Fence.Setting(on: false))
        check(!store.fence(for: folder).on && store.fenceSettings()?.count == 1, "Off is kept as a choice")
        try store.setFence(folder, Fence.Setting(on: true, unasked: true))
        check(store.fence(for: folder).unasked, "and so is not asking")
        try fm.removeItem(at: store.file(Store.fence))
        try store.assign(folder, harness: "openclaw")
        check(!store.fence(for: folder).on, "With a harness that can't be kept it is off, so that the chat starts")
        try store.assign(folder, harness: able)
        try store.setChatPlace(.terminal)
        check(!store.fence(for: folder).on, "and with chats in Terminal")
    }

    /// Other Folder… in the sheet's menu, what the question before a chat ends says, and a send that the window can't take now.
    private static func looseSmall(_ root: URL) async throws {
        let mac = try LooseMac(root, "small", installed: ["claude", "pi"], projects: ["shop"]), state = mac.state
        await mac.ready()
        // Other Folder… in the sheet's menu, the only way on where there is no project yet. The menu itself is in no view that a
        // check can press.
        let editor = GoOnEditor(chat: UUID(), title: "Beans", from: mac.folder, files: [], projects: []), sheet = GoOnSheet(state: state, editor: editor)
        var folders = 0, answer: String?
        state.loose.askFolder = { folders += 1; return answer }
        sheet.choose(GoOnSheet.other)
        check(await soon { folders == 1 } && editor.project.isEmpty && !editor.ready, "Other Folder… asks for one, and nothing is chosen when none is given: \(folders)")
        answer = mac.path("shop")
        sheet.choose(GoOnSheet.other)
        check(await soon { editor.project == mac.path("shop") } && editor.projects.map(\.path) == [mac.path("shop")], "The folder chosen there is the project: \(editor.project)")
        state.choose(mac.path("shop"))
        await state.settled()
        let pi = Harness.named("pi")
        check(CloseConfirmation.words(pi, folder: mac.folder).hasSuffix("from Chats in the sidebar.") && CloseConfirmation.words(pi, folder: mac.path("shop")).hasSuffix("the project's recent chats."),
              "The question before a chat ends says where it is found again")
        state.show(.models)
        let (nobody, sent) = await mac.start(LooseWords(text: "Now?"))
        check(nobody == nil && !sent && state.notice == "Answer what the window asks first. What you wrote is still in the small window.", "What keeps the small window's words from going is said: \(state.notice)")
        await mac.end()
    }

    /// Where the window has them: the sidebar, the menus, the header and the trust question.
    private static func looseWired(_ root: URL) async throws {
        let names = (1 ... 8).map { "project-\($0)" }
        let mac = try LooseMac(root, "wired", installed: ["pi"], projects: names)
        for (index, name) in names.enumerated() { try mac.state.store.record(mac.path(name), time: 100 + index, limit: 40) }
        try mac.state.store.edit(mac.path("project-1"), operation: "toggle")
        mac.state.reload()
        await mac.ready()
        func listed() -> [String] { mac.state.sidebar.map(\.project.name) }
        let without = Array(listed().dropFirst())
        check(listed().first == "Chats" && without.first == "project-1" && without.count == 1 + PickerState.idleProjects && !mac.state.projects.contains { LooseChats.is($0.path) },
              "Before the first chat the sidebar has Chats already, above the pinned project, and the list of projects doesn't: \(listed())")
        let chat = await mac.say()
        check(listed() == ["Chats"] + without, "With the first chat it is where it was, and takes no other's place: \(listed())")
        if let chat { mac.state.requestClose(chat); mac.state.confirmClose() }
        await mac.end()
        for chat in mac.state.terminals.chats { mac.state.requestClose(chat); mac.state.confirmClose() }
        mac.state.select(Project(path: mac.path("project-8")))
        check(await soon { mac.state.terminals.chats.isEmpty } && listed() == ["Chats"] + without, "and stays there without an open chat: \(listed())")
        // Read anew, as at the next start, with the other projects all worked in since.
        try mac.state.store.record(mac.folder, time: 50, limit: 40)
        let next = try LooseMac(root, "wired", installed: ["pi"], projects: names)
        next.state.reload()
        next.state.select(Project(path: next.path("project-8")))
        check(next.state.sidebar.map(\.project.name) == ["Chats"] + without, "The next start lists it too, beside as many projects without chats as before: \(next.state.sidebar.map(\.project.name))")
        check(!OpenRecentMenu.items(mac.state).contains { $0.title == "Chats" } && OpenRecentMenu.items(mac.state).count == names.count, "Open Recent has the folders the person opened")
        mac.state.select(Project(path: mac.folder))
        check(!mac.state.can(.pin) && !mac.state.can(.worktreeChat) && mac.state.can(.looseChat) && !mac.state.can(.goOn) && mac.state.can(.newChat), "Its place needs no pin, and it has no worktree")
        try fm.removeItem(atPath: mac.folder)
        mac.state.reload()
        await mac.state.settled()
        _ = await mac.say()
        check(await soon { mac.state.terminals.shown?.folder == mac.folder } && fm.fileExists(atPath: mac.folder) && mac.state.available(mac.folder), "New Chat on its page makes a deleted folder again: \(mac.state.notice)")
        let shown = mac.state.terminals.shown
        check(ChatHeader.subtitle(mac.state) == "Chats" && shown.map(HeaderMenu.place) == "Pi",
              "The bar says Chats under the chat's name, as the sidebar does, and the harness alone in its tooltip and menu, never the app's own folder: \(ChatHeader.subtitle(mac.state)), \(shown.map(HeaderMenu.place) ?? "no chat")")
        let menu = MenuBarItem(state: mac.state, place: { nil })
        var asked = 0
        menu.actions.newChat = { asked += 1 }
        let entry = menu.entries().first { $0.title == "New Chat" }
        if let entry, let action = entry.action { _ = (entry.target as? NSObject)?.perform(action, with: entry) }
        check(asked == 1, "New Chat is in the menu bar's menu")
        check(SettingsCatalog.sections.last { $0.pane == .general }?.rows == [ShortcutRow.text] && mac.state.shortcut.value == "None", "Settings › General ends with the shortcut, which is None")
        await mac.end()
    }

    /// Real key presses in the small window, which is on no screen.
    private static func looseKeys(_ root: URL) async throws {
        let mac = try LooseMac(root, "keys", installed: ["pi"], projects: ["shop"])
        try mac.state.store.record(mac.path("shop"), time: 100, limit: 20)
        mac.state.reload()
        await mac.ready()
        let window = QuickChatWindow(state: mac.state), quick = window.chat
        window.put = { _ in }
        window.held = { false }
        quick.composer.draft = "What goes well"
        window.toggle()
        guard let panel = window.panel, let content = panel.contentView else { return check(false, "The small window") }
        let usual = ChatComposerKeys.writing
        ChatComposerKeys.writing = { panel.firstResponder as? NSTextView }
        defer { ChatComposerKeys.writing = usual }
        func field(_ view: NSView) -> NSTextField? { (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap(field).first }
        /// The field has the keyboard, and the cursor is where a person finds it.
        func ready() async -> Bool {
            await soon {
                content.layoutSubtreeIfNeeded()
                if !(panel.firstResponder is NSTextView), let field = field(content) { panel.makeFirstResponder(field) }
                guard let text = panel.firstResponder as? NSTextView else { return false }
                return text.selectedRange().length == 0 && text.string == quick.composer.draft
            }
        }
        check(await ready(), "The field has the keyboard as the window opens, with nothing of what was kept selected")
        panel.sendEvent(key(24, .shift, "?"))
        check(await soon { quick.composer.draft == "What goes well?" }, "The next key goes on after what was kept: \(quick.composer.draft)")
        panel.sendEvent(key(36, .shift, "\r"))
        check(await soon { quick.composer.draft == "What goes well?\n" } && window.shown && !quick.sending, "⇧Return begins a line and sends nothing: \(quick.composer.draft.debugDescription)")
        let height = await soon { content.layoutSubtreeIfNeeded(); return panel.frame.height > 90 }, top = panel.frame.maxY
        check(height, "The window has grown with it: \(panel.frame.height)")
        (panel.firstResponder as? NSTextView)?.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        // What is left of an Esc that an input method had: the window hears of it last.
        panel.cancelOperation(nil)
        check(ChatComposerKeys.composing() && window.shown, "Esc while an input method composes is the input method's")
        (panel.firstResponder as? NSTextView)?.insertText("か", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(await soon { quick.composer.draft == "What goes well?\nか" }, "What it composed is in the text once it is chosen: \(quick.composer.draft.debugDescription)")
        panel.sendEvent(key(53, [], "\u{1B}"))
        check(await soon { !window.shown } && quick.composer.draft == "What goes well?\nか" && mac.state.terminals.chats.isEmpty, "Esc closes it and keeps the words")
        window.toggle()
        check(await ready() && abs(panel.frame.maxY - top) < 60, "It opens again with them: \(panel.frame), \(top), \((panel.firstResponder as? NSTextView)?.selectedRange() ?? NSRange()), \(quick.composer.draft)")
        panel.sendEvent(key(36, [], "\r"))
        check(await soon { !window.shown && !quick.sending && quick.empty } && mac.state.terminals.chats.count == 1, "Return sends them: \(mac.state.notice)")
        window.toggle()
        check(await soon { content.layoutSubtreeIfNeeded(); return field(content)?.stringValue == "" }, "The next time the field is empty: \(field(content)?.stringValue ?? "-")")
        window.close()
        await mac.end()
    }
}
