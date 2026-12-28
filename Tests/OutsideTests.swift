import CoreServices
import Foundation

/// What a chat's commands change outside its project: what is asked after a command, and what is found. Real commands on real files,
/// and macOS's own word on them. SHELLSTAR_TEST_ONLY=outside.
extension Tests {
    static func outsideChanges(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("outside")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        outsideAsked(root)
        outsideLines()
        try await outsideFound(root)
        try await outsideLate(root)
        try await outsideQuick(root)
        try await outsideAgents(root)
        try await outsideMissing(root)
        try await outsideOthers(root)
        try await outsideLong(root)
        try await outsideFast(root)
        try await outsideMany(root)
        try await outsideAfter(root)
        try await outsideFar(root)
        #if !ALONE
        try await outsideWired(root)
        #endif
    }

    // MARK: What is asked

    /// The one list of what the app looks at outside a project. A home folder made for it, with the project in its Sites.
    @MainActor static func outsideAsked(_ root: URL) {
        let home = TurnUndo.real(root.path) + "/home", project = home + "/Sites/shop"
        for folder in ["Sites/shop/tools", "Sites/site/src", "Sites/lib", "notes", "Documents", "Library/Caches", ".config/tool", "Desktop"] {
            try? fm.createDirectory(atPath: home + "/" + folder, withIntermediateDirectories: true)
        }
        func file(_ path: String, _ text: String) { fm.createFile(atPath: home + "/" + path, contents: Data(text.utf8)) }
        file("Sites/shop/app.js", "1\n")
        file("Sites/shop/tools/abs.py", "# \(home)/Sites/lib is only spoken of here\nOUT = \"\(home)/Sites/site/src/a.json\"\nurl = 'https://example.com/a/b'\nopen(OUT, 'w')\n")
        file("Sites/shop/tools/up.py", "open('../site/src/b.txt', 'w'); open('~/notes/c.txt')\n")
        file("Sites/shop/tools/deploy.sh", "#!/bin/sh\nROOT=$(cd \"$(dirname \"$0\")/..\" && pwd)\nOUT=\"$ROOT/../site/public\"\nmkdir -p \"$OUT\" && cp dist/* \"$OUT/\"\ncat ../lib/read.txt\n")
        let rules = OutsideRules(project: project, home: home)
        func asked(_ line: String, in folder: String? = nil) -> String {
            let places = OutsidePlaces.of(line, in: folder.map { home + "/" + $0 }, rules)
            func short(_ all: Set<String>) -> String { all.map { $0.hasPrefix(home + "/") ? "~" + $0.dropFirst(home.count) : $0 }.sorted().joined(separator: " ") }
            return short(places.named) + (places.scripted.isEmpty ? "" : " | " + short(places.scripted)) + (places.leaves ? " &" : "")
        }
        // Left: the command, run in the project. Right: the places that macOS is asked about after it, with those that only a script leads to
        // behind the line, and & where they are asked about once more at the turn's end. Nothing: nothing is asked.
        let list: [(String, String)] = [
            // It only reads, or stays in the project.
            ("ls -la ../site", ""), ("cat ../lib/a.txt | grep x", ""), ("cd ../lib && git status && git log -3", ""), ("rg x ~/notes", ""), ("sed -n '1,5p' ../lib/a.txt", ""),
            ("find ../lib -name '*.txt'", ""), ("npm test", ""), ("echo hi > out.txt", ""), ("cp ../lib/a.txt .", ""), ("diff ../lib/a.txt app.js 2>&1", ""), ("python3 -m pytest", ""),
            // The files that it names.
            ("cp app.js ../site/src/app.js", "~/Sites/site/src/app.js"), ("echo x >> ~/notes/n.txt", "~/notes/n.txt"), ("echo x >> ~/.zshrc", "~/.zshrc"),
            ("sed -i '' 's/80/8080/' ../site/src/site.conf", "~/Sites/site/src/site.conf"), ("rm ../lib/a.txt ../lib/b.txt", "~/Sites/lib/a.txt ~/Sites/lib/b.txt"),
            ("mv ../site/src/old.txt ../lib/", "~/Sites/lib ~/Sites/lib/old.txt ~/Sites/site/src/old.txt"), ("cat a b > ../site/both.txt", "~/Sites/site/both.txt"),
            ("cat > ../site/x.md <<'EOF'\nrm ../lib/no.txt\nEOF", "~/Sites/site/x.md"), ("curl -so ../site/a.zip https://example.com/a.zip", "~/Sites/site/a.zip"), ("tool --out=../site/o.txt", "~/Sites/site/o.txt"),
            // A folder that it names, or runs in.
            ("rsync -a dist/ ../site/public/", "~/Sites/site/public"), ("cd ../lib && make", "~/Sites/lib"), ("git -C ../lib commit -qam x", "~/Sites/lib"), ("(cd ../lib && make) && npm test", "~/Sites/lib"), ("(cd ../lib && ls) && touch a.txt", ""),
            ("cd ../lib && git status && touch new.txt", "~/Sites/lib/new.txt"), ("git clone https://example.com/r.git ../lib/r", "~/Sites/lib/r"), ("rm -rf ../lib/*.tmp", "~/Sites/lib"),
            ("OUT=../site/dist; cp app.js \"$OUT/app.js\"", "~/Sites/site/dist/app.js"), ("bash -lc 'cd ../lib && make'", "~/Sites/lib"), ("for f in a b; do cp $f ../site/src/; done", "~/Sites/site/src"),
            ("cd ../lib && npm run dev &", "~/Sites/lib &"), ("(sleep 1; echo x > ../lib/late.txt) &", "~/Sites/lib/late.txt &"),
            // A wide place: only by the name of a file in it.
            ("cp app.js ~/Desktop/", "~/Desktop/app.js"), ("cd ~ && touch a.txt", "~/a.txt"), ("cd .. && make", ""), ("rm -rf ~/Documents", ""), ("echo x > /tmp/made-up-out.txt", "/private/tmp/made-up-out.txt"),
            ("find / -name x -delete", ""), ("find ~ -name x -delete", ""), ("cd /tmp && make", ""), ("mkdir -p ../new && touch ../new/a", "~/Sites/new ~/Sites/new/a"),
            // A closed one: never.
            ("rm -rf ~/Library/Caches/x", ""), ("echo x > ~/.config/tool/settings.json", ""), ("touch ~/.config", ""), ("sudo cp a /usr/local/bin/a", ""), ("cp a /Applications/A.app/Contents/x", ""), ("rm ../site/B.app/x", ""),
            ("echo x > /etc/hosts", ""), ("defaults write com.example.a b c", ""),
            // What the shell alone knows.
            ("cp app.js $WHERE/app.js", ""), ("cd $WHERE && touch a", ""), ("cp app.js ../site/$NAME.js", "~/Sites/site"), ("scp a me@example.com:/srv/a", ""),
            // A script that it runs, and a program's text in the command.
            ("python3 tools/abs.py", " | ~/Sites/site/src/a.json"), ("python3 tools/up.py", " | ~/Sites/site/src/b.txt ~/notes/c.txt"),
            ("sh tools/deploy.sh", " | ~/Sites/site/public"), ("cat tools/abs.py", ""), ("python3 - <<'EOF'\nopen('../lib/p.txt','w')\nEOF", " | ~/Sites/lib/p.txt"),
            ("node -e \"require('fs').writeFileSync('../lib/n.txt','')\"", " | ~/Sites/lib/n.txt"), ("python3 ../lib/gone.py", ""),
        ]
        let wrong = list.compactMap { line, right -> String? in
            let found = asked(line)
            return found == right ? nil : "\n    \(line)\n      asked: \(found)\n      right: \(right)"
        }
        check(wrong.isEmpty, "What is asked: \(list.count) commands, each with the places that macOS is asked about after it" + wrong.joined())
        check(asked("touch a.txt", in: "Sites/lib") == "~/Sites/lib/a.txt" && asked("make", in: "Sites/lib") == "~/Sites/lib" && asked("make", in: "Documents") == "",
              "A command that the harness runs in another folder names that one, unless it is a wide one")
        check(OutsideRules(project: project, home: home).guarded(home + "/Documents/a") && !OutsideRules(project: home + "/Documents/shop", home: home).guarded(home + "/Documents/a") && !rules.guarded(home + "/Sites/lib"),
              "Where macOS asks the person first, nothing is looked at before a command has run")
        check((0 ..< 200).map { "../lib/f\($0)" }.joined(separator: " ").split(separator: " ").count == 200 && OutsidePlaces.of("rm " + (0 ..< 200).map { "../lib/f\($0)" }.joined(separator: " "), rules).named.count == OutsidePlaces.most,
              "No command has more than \(OutsidePlaces.most) places")
    }
    @MainActor static func outsideLines() {
        func words(_ line: String) -> [[String]] { OutsideLine.parts(line, home: "/h").compactMap { if case .step(let step) = $0 { step.words } else { nil } } }
        check(words("a 'b c' \"d $HOME\" e\\ f && g; h | i") == [["a", "b c", "d /h", "e f"], ["g"], ["h"], ["i"]], "A line is read as its steps and their words")
        check(words("a 2>/dev/null >b 2>&1 c") == [["a", "c"]], "Where the output goes is no word")
        let odd = ["", "'", "\"", "\\", "$(", "${", "`", "<<", "<<EOF", "a <<'E' | b\nx", "((", "))", ">", "&", "$", "a\u{0}b", "{", "[", "# x", "a &> b", "a <<< b"]
        for line in odd { _ = OutsideLine.parts(line, home: "/h") }
        check(true, "\(odd.count) broken lines are read to their end")
        let rules = OutsideRules(project: "/tmp/made-up/shop"), clock = ContinuousClock()
        let text = String(repeating: "x = join(\"/tmp/a\", '../b/c') / 2 // see https://example.com/a/b\n", count: 15_000), script = NSTemporaryDirectory() + "outside-long-\(getpid())"
        try? Data(text.utf8).write(to: URL(fileURLWithPath: script))
        defer { try? fm.removeItem(atPath: script) }
        let program = clock.measure { _ = OutsidePlaces.of("python3 " + script, rules) }, shell = clock.measure { _ = OutsidePlaces.of("sh " + script, rules) }
        let inline = clock.measure { _ = OutsidePlaces.of("cat > ../a.py <<'EOF'\n" + text + "EOF", rules) }
        check(max(program, shell, inline) < .seconds(10), "The longest texts are read in good time: a program \(program), a shell's script \(shell), a file in the command \(inline)")
    }

    // MARK: What is found

    /// A chat's commands on a made-up project with others beside it: each is said as a harness says it, and really run.
    @MainActor private final class OutsideBench {
        let place: String, watch: OutsideWatch
        private(set) var said: [String: [UndoOutside]] = [:], missing: [String: Bool] = [:]
        private var calls: [String: ChatToolCall] = [:], number = 0
        private(set) var turn = "", ended = false

        init(_ place: String, project: String = "shop", company: OutsideCompany = OutsideCompany(), harness: String = "claude") {
            self.place = place
            watch = OutsideWatch(harness: harness, folder: place + "/" + project, company: company, rules: OutsideRules(project: place + "/" + project, home: place + "/home"))
            watch.tell = { [weak self] in
                self?.said[$2] = $0
                self?.missing[$2] = $1
            }
        }
        /// Folders beside a project, with files that have been there for a while.
        static func world(_ root: URL, _ name: String) async throws -> String {
            let place = TurnUndo.real(root.path) + "/" + name
            for folder in ["shop/tools", "shop/dist", "site/src", "site/public", "lib", "notes", "home"] { try fm.createDirectory(atPath: place + "/" + folder, withIntermediateDirectories: true) }
            func file(_ path: String, _ text: String) { fm.createFile(atPath: place + "/" + path, contents: Data(text.utf8)) }
            for index in 1 ... 5 { file("shop/dist/p\(index).html", "<p>\(index)\n"); file("lib/f\(index).txt", "line \(index)\n") }
            file("shop/app.js", "1\n"); file("site/src/site.conf", "port = 80\n"); file("site/src/old.txt", "old\n"); file("site/src/settings.json", "{}\n"); file("notes/plan.txt", "plan\n")
            // What this writes stands nowhere in the command: the whole folder is asked about.
            file("lib/Makefile", ".PHONY: b c\nb:\n\techo b > b.txt\nc:\n\techo c > c.txt\n")
            file("shop/tools/abs.py", "open(\"\(place)/site/src/abs.json\", \"w\").write(\"{}\")\n")
            file("shop/tools/save.py", "import os\nopen('src/t.tmp', 'w').write('[]')\nos.replace('src/t.tmp', 'src/settings.json')\n")
            // A file's own time has to be older than a command's by more than a harness may be late.
            try await Task.sleep(for: .seconds(1.5))
            return place
        }
        func begin(_ id: String) { (turn, ended) = (id, false); hear(.turnStarted(id: id)) }
        func hear(_ event: ChatEvent) { watch.hear(event, in: ended ? nil : turn) { calls[$0] } }
        /// `began`: when it did by the harness's own clock, as Codex says it.
        func say(_ line: String, _ status: ChatToolCall.Status = .running, background: Bool = false, began: Date? = nil) -> String {
            number += 1
            let id = "run-\(number)", input = String(decoding: try! JSONSerialization.data(withJSONObject: ["command": line, "run_in_background": background]), as: UTF8.self)
            calls[id] = ChatToolCall(name: "Bash", kind: .execute, title: line, input: input, inputState: .whole, status: status)
            hear(.toolInput(id: id, input))
            if let began { hear(.toolUpdated(id: id, ChatToolUpdate(began: began))) }
            return id
        }
        /// As an agent of Codex's does, in a conversation of its own. `asks`: its step is said in the chat as well.
        func agent(_ line: String, asks: Bool = false) async throws {
            number += 1
            let id = "run-\(number)", input = String(decoding: try JSONSerialization.data(withJSONObject: ["command": line]), as: UTF8.self)
            func say(_ event: ChatEvent) { hear(.work(of: "agent", event)); if asks { hear(.child(of: "spawn", event)) } }
            hear(.work(of: "agent", .turnStarted(id: "its own")))
            calls[id] = ChatToolCall(name: "commandExecution", kind: .execute, title: line, input: input, inputState: .whole, status: .running)
            say(.toolStarted(id: id, name: "commandExecution", kind: .execute, title: line))
            say(.toolInput(id: id, input))
            say(.toolUpdated(id: id, ChatToolUpdate(began: Date())))
            try await shell(line)
            calls[id]?.status = .done
            say(.toolFinished(id: id, output: "", failed: false))
            hear(.work(of: "agent", .turnEnded(.endTurn, usage: nil)))
        }
        /// As OpenCode does: first "bash", then what it runs, and at the end no word of what kind of call it was.
        func named(_ line: String) async throws {
            number += 1
            let id = "run-\(number)", input = String(decoding: try JSONSerialization.data(withJSONObject: ["command": line]), as: UTF8.self)
            calls[id] = ChatToolCall(name: "bash", kind: .execute, title: "bash", input: "{}", inputState: .whole)
            hear(.toolStarted(id: id, name: "bash", kind: .execute, title: "bash"))
            calls[id] = ChatToolCall(name: "bash", kind: .execute, title: line, input: input, inputState: .whole, status: .running)
            hear(.toolInput(id: id, input))
            try await shell(line)
            calls[id]?.kind = .edit
            over(id)
        }
        /// As Hermes Agent does: a title in short, and the command where the output comes.
        func shortly(_ line: String) async throws {
            number += 1
            let id = "run-\(number)"
            calls[id] = ChatToolCall(name: "terminal", kind: .execute, title: "echo a + 1 command", status: .running)
            hear(.toolStarted(id: id, name: "terminal", kind: .execute, title: "echo a + 1 command"))
            hear(.toolOutputDelta(id: id, "$ " + line))
            try await shell(line)
            over(id)
        }
        func over(_ id: String) { calls[id]?.status = .done; hear(.toolFinished(id: id, output: "", failed: false)) }
        /// Runs a command. `meanwhile`: what somebody else does while it does.
        func run(_ line: String, _ meanwhile: @MainActor () async throws -> Void = {}) async throws {
            let id = say(line)
            try await shell(line, meanwhile)
            over(id)
        }
        func shell(_ line: String, in folder: String = "shop", _ meanwhile: @MainActor () async throws -> Void = {}) async throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-fc", line]
            process.currentDirectoryURL = URL(fileURLWithPath: place + "/" + folder)
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            try await meanwhile()
            while process.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        }
        func write(_ path: String, _ text: String = "mine\n") { try? Data(text.utf8).write(to: URL(fileURLWithPath: place + "/" + path)) }
        func answered() async throws {
            let end = ContinuousClock.now + .seconds(30)
            while watch.open > 0 { if ContinuousClock.now > end { throw UndoFault("macOS gave no answer") }; try await Task.sleep(for: .milliseconds(20)) }
        }
        func end() async throws {
            ended = true
            watch.hear(.turnEnded(.endTurn, usage: nil), in: turn) { calls[$0] }
            try await answered()
        }
        /// What the turn changed: + new, - deleted, ~ changed, > moved, and ? behind what may be another's.
        func list(_ turn: String? = nil) -> String {
            (said[turn ?? self.turn] ?? []).map { file in
                func short(_ path: String) -> String { String(path.dropFirst(place.count + 1)) }
                let sign = file.old != nil ? short(file.old!) + ">" : [.new: "+", .deleted: "-", .changed: "~"][file.kind]!
                return sign + short(file.path) + (file.sure ? "" : "?")
            }.joined(separator: " ")
        }
    }

    @MainActor static func outsideFound(_ root: URL) async throws {
        // One command in a turn, each in a world of its own, side by side.
        let list: [(String, String)] = [
            ("cp app.js ../site/src/app.js", "+site/src/app.js"), ("echo more >> ../notes/plan.txt", "~notes/plan.txt"), ("sed -i '' 's/80/8080/' ../site/src/site.conf", "~site/src/site.conf"),
            ("rm ../lib/f1.txt", "-lib/f1.txt"), ("mv ../site/src/old.txt ../notes/old.txt", "site/src/old.txt>notes/old.txt"), ("cp app.js ../notes/plan.txt", "~notes/plan.txt"),
            ("rsync -a dist/ ../site/public/", "+site/public/p1.html +site/public/p2.html +site/public/p3.html +site/public/p4.html +site/public/p5.html"),
            ("cd ../lib && git init -q . && git add -A && echo two >> f2.txt", "~lib/f2.txt"), ("cd ../site && python3 ../shop/tools/save.py", "~site/src/settings.json"),
            ("python3 tools/abs.py", "+site/src/abs.json?"), ("echo a > ../notes/t.txt && rm ../notes/t.txt", ""), ("cd ../lib && make c && rm c.txt f1.txt", "-lib/f1.txt"), ("mkdir ../notes/empty", ""), ("chmod 600 ../notes/plan.txt", ""),
            ("mv ../lib ../lib2", "lib/Makefile>lib2/Makefile lib/f1.txt>lib2/f1.txt lib/f2.txt>lib2/f2.txt lib/f3.txt>lib2/f3.txt lib/f4.txt>lib2/f4.txt lib/f5.txt>lib2/f5.txt"), ("rm -r ../lib", "-lib/Makefile -lib/f1.txt -lib/f2.txt -lib/f3.txt -lib/f4.txt -lib/f5.txt"),
            ("mv app.js ../notes/", "+notes/app.js"), ("echo in > in.txt", ""), ("ln -s ../notes link && echo x > link/x.txt", "+notes/x.txt"), ("echo x >> ../Notes/PLAN.txt", "~notes/plan.txt"),
            ("mkdir ../site/new && mv ../lib/f1.txt ../lib/f2.txt ../site/new/", "lib/f1.txt>site/new/f1.txt lib/f2.txt>site/new/f2.txt"), ("cp -p dist/p1.html ../notes/plan.txt", "~notes/plan.txt"),
            ("mv ../lib/f1.txt .", "-lib/f1.txt"), ("tar cf t.tar dist && tar xf t.tar -C ../notes", "+notes/dist/p1.html +notes/dist/p2.html +notes/dist/p3.html +notes/dist/p4.html +notes/dist/p5.html"),
        ]
        let runs = list.enumerated().map { index, one in
            Task { @MainActor () throws -> String? in
                let bench = OutsideBench(try await OutsideBench.world(root, "one-\(index)"))
                bench.begin("t")
                try await bench.run(one.0)
                try await bench.end()
                return bench.list() == one.1 ? nil : "\n    \(one.0)\n      found: \(bench.list())\n      right: \(one.1)"
            }
        }
        var wrong: [String] = []
        for run in runs { if let words = try await run.value { wrong.append(words) } }
        check(wrong.isEmpty, "What is found: \(list.count) commands, each really run, with the files that changed outside the project" + wrong.joined())

        let bench = OutsideBench(try await OutsideBench.world(root, "turns"))
        bench.begin("first")
        try await bench.run("echo a > ../notes/a.txt; echo b > ../notes/b.txt")
        // As a model does, which writes its next step first.
        try await Task.sleep(for: .seconds(1))
        try await bench.run("rm ../notes/a.txt")
        try await bench.run("mv ../notes/b.txt ../lib/b.txt")
        try await bench.run("echo c >> ../lib/f1.txt")
        try await bench.end()
        check(bench.list() == "+lib/b.txt ~lib/f1.txt", "What a turn made and took away again is no change, and what it made and moved is new where it lies: \(bench.list())")
        bench.begin("second")
        try await bench.run("nohup sh -c 'sleep 1; echo up > ../lib/late.txt' >/dev/null 2>&1 &")
        try await bench.answered()
        let early = bench.list()
        try await Task.sleep(for: .seconds(1.2))
        try await bench.end()
        func file(_ path: String, _ kind: UndoFile.Kind, sure: Bool = true) -> UndoOutside { UndoOutside(path: path, kind: kind, sure: sure) }
        let two: [(UndoFile.Kind, UndoFile.Kind, UndoFile.Kind?)] = [(.new, .deleted, nil), (.new, .changed, .new), (.changed, .deleted, .deleted), (.deleted, .new, .changed), (.changed, .changed, .changed)]
        check(two.allSatisfy { OutsideWatch.joined(file("/a", $0), file("/a", $1))?.kind == $2 } && OutsideWatch.joined(file("/a", .new, sure: false), file("/a", .changed))?.sure == true,
              "What two commands of a turn did to one file is one change")
        let doubt: [(UndoFile.Kind, UndoFile.Kind, UndoFile.Kind, Bool)] = [(.changed, .deleted, .deleted, false), (.deleted, .new, .changed, false), (.changed, .changed, .changed, true), (.new, .changed, .new, true), (.deleted, .deleted, .deleted, true)]
        let told = doubt.map { OutsideWatch.joined(file("/a", $0.0), file("/a", $0.1, sure: false)) }
        check(zip(told, doubt).allSatisfy { $0?.kind == $1.2 && $0?.sure == $1.3 }, "Where the first is the chat's for certain and the second may be the person's, what only the second did is not the chat's for certain: \(told.map { $0?.sure ?? false })")
        bench.begin("gone")
        try await bench.run("echo a > ../notes/gone.txt; echo b > ../notes/stays.txt")
        try await bench.answered()
        let during = bench.list()
        try fm.removeItem(atPath: bench.place + "/notes/gone.txt")
        try await bench.end()
        check(during == "+notes/gone.txt +notes/stays.txt" && bench.list() == "+notes/stays.txt", "A new file that is gone by the turn's end is no change, whoever took it away: \(bench.list())")
        bench.begin("away")
        try await bench.run("mv ../lib/f5.txt ../lib/g5.txt")
        try await bench.answered()
        let went = bench.list()
        try await bench.run("rm ../lib/g5.txt")
        try await bench.answered()
        check(went == "lib/f5.txt>lib/g5.txt" && bench.list() == "-lib/f5.txt", "One that was moved and then taken away is gone from where it was, while the turn runs already: \(went), then \(bench.list())")
        try await bench.end()
        bench.begin("background")
        let id = bench.say("sleep 1; echo up > ../lib/later.txt", background: true)
        bench.over(id)
        try await bench.shell("sleep 1; echo up > ../lib/later.txt")
        try await bench.end()
        check(bench.list() == "+lib/later.txt", "So is what the harness itself runs in the background: \(bench.list())")
        bench.begin("second")
        check(early == "" && bench.list() == "+lib/late.txt", "What a command left running has written by the turn's end is found then: \(bench.list())")
        check(bench.list("first") == "+lib/b.txt ~lib/f1.txt", "An earlier turn's list stays")
    }

    /// Codex says a short command when it has written already.
    @MainActor static func outsideLate(_ root: URL) async throws {
        var wrong: [String] = []
        for (index, (line, right)) in [("echo a > ../notes/a.txt", "+notes/a.txt"), ("echo more >> ../notes/plan.txt", "~notes/plan.txt"), ("cd ../lib && echo two >> f2.txt", "~lib/f2.txt"), ("mv ../lib/f1.txt ../notes/f1.txt", "lib/f1.txt>notes/f1.txt"),
                                          ("sed -i '' 's/80/8080/' ../site/src/site.conf", "~site/src/site.conf"), ("mv app.js ../notes/", "+notes/app.js"), ("cp -p dist/p1.html ../lib/", "+lib/p1.html"), ("mv ../notes ../lib/", "notes/plan.txt>lib/notes/plan.txt"),
                                          ("rm ../lib/f3.txt; rm -r ../notes", "-lib/f3.txt -notes"), ("echo a > ../notes/t.txt; rm ../notes/t.txt", "")].enumerated() {
            let bench = OutsideBench(try await OutsideBench.world(root, "late-\(index)"))
            bench.begin("t")
            try await bench.shell(line)
            bench.over(bench.say(line))
            try await bench.end()
            let found = bench.list()
            if found != right { wrong.append("\n    \(line)\n      found: \(found)\n      right: \(right)") }
        }
        let beside = try await OutsideBench.world(root, "late-name")
        let words = OutsidePlaces.of("mv ../lib/a ../lib/b; rm ../lib/c ../lib/d; echo x > ../lib/c", OutsideRules(project: beside + "/shop"))
        check(Set(words.taken.map { ($0 as NSString).lastPathComponent }) == ["a", "d"], "What a command only takes away is known by its words: \(words.taken.count)")
        // Written beside and then moved over another one, as many programs save: that one was there before, unless it was as new.
        let saved = beside + "/notes/saved.txt"
        fm.createFile(atPath: saved, contents: Data())
        var info = stat(), swap = OutsideCommand(line: "", said: 0, began: Date(), from: (0, Date()))
        lstat(saved, &info)
        swap.places = OutsidePlaces(named: [saved])
        let kinds = [0, kFSEventStreamEventFlagItemCreated].flatMap { flag in
            swap.changes([OutsideEvents.Event(path: saved, flags: kFSEventStreamEventFlagItemRenamed, id: 1, number: UInt64(info.st_ino)),
                          OutsideEvents.Event(path: saved, flags: kFSEventStreamEventFlagItemRenamed | flag, id: 2, number: 1)], OutsideRules(project: beside + "/shop")) { _ in false }.files.map(\.kind)
        }
        check(kinds == [.changed, .new], "A file that took the place of an older one has changed, and isn't new: \(kinds)")
        let slow = OutsideBench(beside)
        slow.begin("t")
        try await slow.named("cd ../lib && make b")
        try await slow.end()
        let short = OutsideBench(slow.place, harness: "hermes")
        short.begin("t")
        try await short.shortly("echo a > ../notes/b.txt; echo c > ../lib/c.txt")
        try await short.end()
        check(short.list() == "+lib/c.txt +notes/b.txt", "And one with a short title by the command that stands in its output: \(short.list())")
        check(slow.list() == "+lib/b.txt", "A call that has only its tool's name at first goes by the command that comes later: \(slow.list())")
        check(wrong.isEmpty, "A command that is said only once it has written is asked about all the same" + wrong.joined())
        let bench = OutsideBench(try await OutsideBench.world(root, "at-end"))
        bench.begin("t")
        try await bench.shell("echo a > ../notes/a.txt; echo b > ../lib/b.txt")
        try await Task.sleep(for: .seconds(1))
        bench.over(bench.say("cd ../lib && echo b > b.txt; echo a > ../notes/a.txt", .done))
        try await bench.end()
        check(bench.list() == "+lib/b.txt +notes/a.txt", "And one that is said only at its end goes by the time since the last step: \(bench.list())")
    }

    /// A turn's commands without a pause between them, on files that are some seconds old: macOS calls those new still, and what one command made
    /// the next has taken away by the time that anybody asks. Said as they begin, and as Codex does, once they are over.
    @MainActor static func outsideQuick(_ root: URL) async throws {
        let lines = ["cp app.js ../site/app.txt", "sed -i '' s/a/b/ ../site/young.conf", "rm ../site/old.txt", "mv ../site/a.txt ../site/b.txt", "echo x > ../site/t.txt", "rm ../site/t.txt", "echo y > ../site/u.txt; mv ../site/u.txt ../site/v.txt",
                     "echo more >> ../site/app.txt", "mv ../site/b.txt ../site/c.txt", "mv ../lib/f1.txt ../lib/g1.txt", "rm ../lib/g1.txt", "mv ../lib/f2.txt ../lib/way.txt && mv ../lib/way.txt ../lib/g2.txt"]
        let right = "-lib/f1.txt lib/f2.txt>lib/g2.txt +site/app.txt site/a.txt>site/c.txt -site/old.txt +site/v.txt ~site/young.conf"
        var wrong: [String] = []
        for harness in ["claude", "codex", "codex without its clock"] {
            let bench = OutsideBench(try await OutsideBench.world(root, "quick-\(harness.count)"))
            for (name, text) in [("a.txt", "a"), ("young.conf", "a"), ("old.txt", "old")] { bench.write("site/" + name, text) }
            try await Task.sleep(for: .seconds(1.2))
            bench.begin("t")
            if harness != "claude" { try await Task.sleep(for: .seconds(1)) }
            for line in lines {
                if harness == "claude" { let id = bench.say(line); try await bench.shell(line); bench.over(id); continue }
                try await bench.shell(line)
                bench.over(bench.say(line, began: harness == "codex" ? Date(timeIntervalSinceNow: -0.01) : nil))
            }
            try await bench.end()
            if bench.list() != right || bench.missing["t"] != false { wrong.append("\n    \(harness), missing \(bench.missing["t"] ?? false)\n      found: \(bench.list())\n      right: \(right)") }
        }
        check(wrong.isEmpty, "\(lines.count) commands without a pause: what is made and gone is no change, a file changed in place isn't new, and a moved one is one row" + wrong.joined())

        // The next command takes the file away once macOS has answered, and before anybody looks whether it is there. Also where macOS has lost it.
        for lost in [false, true] {
            let between = OutsideBench(try await OutsideBench.world(root, "between-\(lost)"))
            between.begin("t")
            between.watch.macOS = { since, places in
                let events = lost ? nil : await OutsideEvents.since(since, at: places)
                try? await Task.sleep(for: .milliseconds(200))
                try? await between.shell("rm ../site/t.txt; mv ../site/u.txt ../site/v.txt")
                return events
            }
            try await between.run("echo x > ../site/t.txt; echo y > ../site/u.txt")
            between.watch.macOS = { lost ? nil : await OutsideEvents.since($0, at: $1) }
            let next = ["rm ../site/t.txt", "mv ../site/u.txt ../site/v.txt"].map { between.say($0) }
            try await between.answered()
            next.forEach(between.over)
            try await between.end()
            check(between.list() == "+site/v.txt" && between.missing["t"] == false, "One that goes just as it is looked for is made and gone as well\(lost ? ", without macOS's word" : ""): \(between.list())")
        }

        // The words of five commands come together, long after the first ones have written.
        let burst = ["echo x >> ../home/.zshrc", "mkdir -p ../home/.config/tool && echo x > ../home/.config/tool/a", "echo x > ../lib/f1.txt", "mkdir -p ../home/Documents && echo x > ../home/Documents/c.txt", "cd ../lib && make b"]
        var lists: [String] = []
        for clock in [true, false] {
            let bench = OutsideBench(try await OutsideBench.world(root, "burst-\(clock)"))
            bench.begin("t")
            try await Task.sleep(for: .seconds(1))
            var began: [Date] = []
            for line in burst { began.append(Date()); try await bench.shell(line); try await Task.sleep(for: .milliseconds(150)) }
            try await Task.sleep(for: .seconds(1))
            for (line, at) in zip(burst, began) { bench.over(bench.say(line, began: clock ? at.addingTimeInterval(0.1) : nil)) }
            try await bench.end()
            lists.append(bench.list() + (bench.missing["t"] == true ? " and more" : ""))
        }
        check(lists[0] == "+home/.zshrc +home/Documents/c.txt +lib/b.txt ~lib/f1.txt", "Words that come late find it all by the harness's own clock: \(lists[0])")
        check(lists[1] == "+home/.zshrc? +home/Documents/c.txt? ~lib/f1.txt?", "And without one, what the commands write by their own words may be theirs: \(lists[1])")
        let held = OutsideBench(try await OutsideBench.world(root, "held"))
        held.begin("t")
        try await Task.sleep(for: .seconds(0.7))
        try await held.shell("cd ../lib && make b")
        try await Task.sleep(for: .seconds(1.2))
        // Even the harness's own word of the beginning is late.
        held.over(held.say("cd ../lib && make b", began: Date(timeIntervalSinceNow: -0.4)))
        try await held.end()
        check(held.list() == "" && held.missing["t"] == true, "A file in a command's folder that changed before a word which was held up is no one's for certain, and the list says that something may be missing: \(held.list())")
    }

    /// Agents that have a conversation of their own.
    @MainActor static func outsideAgents(_ root: URL) async throws {
        let bench = OutsideBench(try await OutsideBench.world(root, "agents"), harness: "codex")
        bench.begin("t")
        try await bench.agent("cp app.js ../site/app.txt")
        try await bench.agent("rm ../site/src/old.txt", asks: true)
        try await bench.run("echo x > ../notes/own.txt")
        try await bench.answered()
        let during = bench.list()
        try await bench.end()
        try await Task.sleep(for: .seconds(0.7))
        try await bench.agent("cd ../lib && make b")
        try await bench.answered()
        check(during == "+notes/own.txt +site/app.txt -site/src/old.txt" && bench.list() == "+lib/b.txt +notes/own.txt +site/app.txt -site/src/old.txt",
              "What an agent changes in a conversation of its own is the turn's, also when it works on after that is over: \(during) | \(bench.list())")
        bench.begin("next")
        try await bench.run("echo y > ../notes/next.txt")
        try await bench.end()
        check(bench.list() == "+notes/next.txt" && bench.list("t").contains("+lib/b.txt"), "And the next turn's list is its own: \(bench.list())")
    }

    /// macOS has lost some of what happened, or is slow to say it.
    @MainActor static func outsideMissing(_ root: URL) async throws {
        let place = try await OutsideBench.world(root, "lost")
        try fm.createDirectory(atPath: place + "/home/Documents/made", withIntermediateDirectories: true)
        let bench = OutsideBench(place)
        bench.watch.macOS = { _, _ in nil }
        bench.begin("near")
        for line in ["echo x > ../notes/n.txt", "sed -i '' 's/80/8080/' ../site/src/site.conf", "cd ../lib && make b && rm f1.txt && mv f2.txt g2.txt", "echo x >> ../home/.zshrc", "echo t > ../notes/t.txt", "rm ../notes/t.txt"] { try await bench.run(line) }
        try await bench.end()
        check(bench.list() == "+home/.zshrc +lib/b.txt -lib/f1.txt lib/f2.txt>lib/g2.txt +notes/n.txt ~site/src/site.conf" && bench.missing["near"] == false,
              "Where macOS has lost something, the places are looked at again: \(bench.list()), missing \(bench.missing["near"] ?? false)")
        bench.begin("far")
        try await bench.run("cd ../home/Documents/made && echo x > x.txt && make")
        try await bench.end()
        check(bench.list() == "+home/Documents/made/x.txt" && bench.missing["far"] == true, "In a folder where macOS asks the person first nobody looks, and the list says that something may be missing: \(bench.list())")
        bench.begin("gone")
        try await bench.shell("rm ../notes/plan.txt")
        bench.over(bench.say("rm ../notes/plan.txt"))
        try await bench.end()
        check(bench.list() == "" && bench.missing["gone"] == true, "Nor does anybody know of a file that was gone before it was looked at: \(bench.list())")

        bench.watch.macOS = { try? await Task.sleep(for: .seconds(2.5)); return await OutsideEvents.since($0, at: $1) }
        bench.begin("slow")
        try await bench.run("echo x > ../notes/slow.txt")
        try await Task.sleep(for: .seconds(2))
        let meanwhile = bench.missing["slow"]
        try await bench.end()
        check(meanwhile == true && bench.missing["slow"] == false && bench.list() == "+notes/slow.txt", "While macOS is slow to answer the list says so, and no longer once it has: \(bench.list())")

        var late = 0
        for number in 0 ..< 30 {
            let path = place + "/notes/quick-\(number)", since = OutsideEvents.newest
            fm.createFile(atPath: path, contents: Data())
            // At once, when it mostly doesn't know yet.
            if await OutsideEvents.since(since, at: [path], rest: .zero)?.contains(where: { $0.path == path && $0.number != nil }) != true { late += 1 }
        }
        check(late == 0, "Asked right after a file was written, macOS knew of it each time: \(late) of 30 missed")
        let rules = OutsideRules(project: place + "/shop", home: place + "/home"), words = OutsidePlaces.of("cp a ../lib/a; sed -i '' s/a/b/ ../lib/b; echo x >> ../lib/c; perl -pi -e 's/a/b/' ../lib/d; tool ../lib/e; echo x > ../lib/f; sed -i '' s/a/b/ ../lib/f; rm ../lib/g", rules)
        func names(_ all: Set<String>) -> String { all.map { ($0 as NSString).lastPathComponent }.sorted().joined(separator: " ") }
        check(names(words.written) == "a b c d f" && names(words.edited) == "b d" && names(words.taken) == "g", "What a command writes, only changes in place and only takes away is known by its words: \(names(words.written)) | \(names(words.edited)) | \(names(words.taken))")
    }

    // MARK: Whose it was

    @MainActor static func outsideOthers(_ root: URL) async throws {
        let bench = OutsideBench(try await OutsideBench.world(root, "person"))
        bench.begin("before")
        try await bench.run("echo a > ../notes/before.txt")
        try await bench.end()
        try fm.removeItem(atPath: bench.place + "/lib/f5.txt")
        try await Task.sleep(for: .seconds(1))
        bench.begin("right after")
        try await bench.run("cd ../lib && echo z > z.txt && make c")
        try await bench.end()
        check(bench.list() == "+lib/c.txt +lib/z.txt", "What the person took away before the turn began is none of its changes, however soon its first command came: \(bench.list())")
        try fm.removeItem(atPath: bench.place + "/lib/c.txt")
        bench.begin("steps")
        try await bench.run("echo a > ../lib/a.txt")
        try await bench.answered()
        // The model writes its next step, and the person works in the same folder.
        bench.write("lib/person.txt"); bench.write("lib/f1.txt"); try fm.removeItem(atPath: bench.place + "/lib/f2.txt")
        try await Task.sleep(for: .seconds(1))
        try await bench.run("cd ../lib && make b")
        try await bench.end()
        // What they took away has no time of its own: it may be the chat's.
        check(["+lib/a.txt +lib/b.txt", "+lib/a.txt +lib/b.txt -lib/f2.txt?"].contains(bench.list()), "What the person changes between two steps, in the folder that the next one runs in, is not the chat's: \(bench.list())")

        bench.begin("asked")
        let id = bench.say("cd ../lib && make c", .pending), twin = bench.say("cd ../lib && make c")
        bench.hear(.approval(id: "q", ChatApproval(tool: id, kind: .execute, summary: "Run it")))
        try await Task.sleep(for: .milliseconds(200))
        bench.write("lib/f3.txt"); try fm.removeItem(atPath: bench.place + "/lib/f4.txt")
        try await Task.sleep(for: .seconds(1))
        bench.hear(.approvalResolved(id: "q", .chosen(.once)))
        try await bench.shell("cd ../lib && make c")
        bench.over(id); bench.over(twin)
        try await bench.end()
        check(bench.list() == "+lib/c.txt", "Nor what they change while a command waits for their yes: \(bench.list())")

        bench.begin("stopped")
        let never = bench.say("rm ../notes/plan.txt", .pending)
        _ = bench.say("rm ../notes/plan.txt")
        bench.hear(.approval(id: "q", ChatApproval(tool: never, kind: .execute, summary: "Run it")))
        try await Task.sleep(for: .milliseconds(200))
        try fm.removeItem(atPath: bench.place + "/notes/plan.txt")
        try await bench.end()
        check(bench.list() == "", "Nor after a question that nobody answered: \(bench.list())")

        bench.begin("reads")
        try await bench.run("cd ../lib && cat *.txt; sleep 0.6") { bench.write("lib/f1.txt", "again\n") }
        try await bench.end()
        check(bench.list() == "", "Nothing is asked where a command only read: \(bench.list())")

        // Another chat, at the same time.
        let company = OutsideCompany(), place = try await OutsideBench.world(root, "company")
        let one = OutsideBench(place, company: company), two = OutsideBench(place, project: "notes", company: company), far = OutsideBench(place, project: "site", company: company)
        one.begin("t"); two.begin("t")
        let first = one.say("cd ../lib && make"), second = two.say("cd ../lib && make")
        try await one.shell("echo 1 > ../lib/one.txt"); try await two.shell("echo 2 > ../lib/two.txt", in: "notes")
        one.over(first); two.over(second)
        try await one.answered(); try await two.answered()
        check(one.list() == "+lib/one.txt? +lib/two.txt?" && two.list() == one.list(), "Two chats' commands in one folder at the same time: each file may be the other's, in both: \(one.list()) | \(two.list())")
        try await Task.sleep(for: .seconds(1))
        try await one.run("echo 3 > ../lib/three.txt")
        try await one.answered()
        check(one.list().contains("+lib/three.txt") && !one.list().contains("three.txt?"), "Once the other's is over, the next one's file is the chat's alone: \(one.list())")
        far.begin("t")
        try await one.run("echo 4 > ../site/src/four.txt")
        try await one.answered()
        check(one.list().contains("+site/src/four.txt?"), "A file in the project of a chat that is at work just then may be that one's: \(one.list())")
        try await far.end()
        try await Task.sleep(for: .seconds(1))
        try await one.run("echo 5 > ../site/src/five.txt")
        try await one.end()
        check(one.list().contains("+site/src/five.txt") && !one.list().contains("five.txt?"), "And once that one rests, not: \(one.list())")
        try await two.end()

        var closed: OutsideBench? = OutsideBench(place, project: "notes", company: company)
        closed?.begin("t")
        _ = closed?.say("cd ../lib && make")
        try await Task.sleep(for: .milliseconds(300))
        /// Those that nobody has said are over.
        func open() -> Int { let later = Date(timeIntervalSinceNow: 1); return company.others(than: UUID(), from: later, to: later).count }
        let before = open()
        closed = nil
        try await Task.sleep(for: .milliseconds(300))
        check(before == 2 && open() == 0, "A chat that is closed in the middle of its work is at work nowhere any more: \(before), then \(open())")

        var command = OutsideCommand(line: "cd ../lib && npm run dev", said: 0, began: Date(timeIntervalSinceNow: -90), from: (0, Date(timeIntervalSinceNow: -90)), ended: Date())
        command.places = OutsidePlaces(named: [place + "/lib", place + "/notes/plan.txt"])
        let changes = command.changes([place + "/lib/three.txt", place + "/notes/plan.txt"].map { OutsideEvents.Event(path: $0, flags: kFSEventStreamEventFlagItemModified, id: 1) }, OutsideRules(project: place + "/shop")) { _ in false }.files
        command.places.written = [place + "/notes/plan.txt"]
        let written = command.changes([OutsideEvents.Event(path: place + "/notes/plan.txt", flags: kFSEventStreamEventFlagItemModified, id: 1)], OutsideRules(project: place + "/shop")) { _ in false }.files
        // Nobody looked there before the command, as in Documents or in a very large folder: then the file's own time alone tells.
        command.began = Date()
        let older = command.changes([OutsideEvents.Event(path: place + "/lib/three.txt", flags: kFSEventStreamEventFlagItemModified, id: 1)], OutsideRules(project: place + "/shop")) { _ in false }.files
        let renamed = command.changes([OutsideEvents.Event(path: place + "/lib/three.txt", flags: kFSEventStreamEventFlagItemRenamed, id: 1)], OutsideRules(project: place + "/shop")) { _ in false }.files
        check(older.isEmpty && renamed.isEmpty, "A file that changed last before the command is none of its changes, whatever macOS tells of it: \(older.map(\.path))")
        check(changes.map(\.path) == [place + "/lib/three.txt", place + "/notes/plan.txt"] && changes.map(\.sure) == [false, false] && written.map(\.sure) == [true],
              "In the folder of a command that ran longer than a minute, and in a file that it only names, a change may be anybody's; what it writes by its own words is still the chat's: \(changes.map(\.sure)), \(written.map(\.sure))")
    }

    // MARK: Disks on the network

    /// Folders that stand for disks on the network: neither a row's words nor what is asked after a command goes into them.
    @MainActor static func outsideFar(_ root: URL) async throws {
        let place = TurnUndo.real(root.path) + "/far"
        for folder in ["shop/nas/x", "site/src", "disk/x"] { try fm.createDirectory(atPath: place + "/" + folder, withIntermediateDirectories: true) }
        try fm.createSymbolicLink(atPath: place + "/shop/link", withDestinationPath: "nas/x")
        try fm.createSymbolicLink(atPath: place + "/site/link", withDestinationPath: "../disk")
        fm.createFile(atPath: place + "/disk/x/run.py", contents: Data("open('\(place)/site/src/b.txt', 'w')\n".utf8))
        FarDisk.made.withLock { $0 = [place + "/shop/nas", place + "/disk"] }
        defer { FarDisk.made.withLock { $0 = [] } }
        func row(_ folder: String, in project: String = "shop") -> String { ChatShellWords.row("cd \(place)/\(folder) && ls", tool: "bash", folder: place + "/" + project) }
        let rows = ["shop/nas", "shop/nas/x", "shop/link", "disk/x"].map { row($0) }
        check(rows.allSatisfy { $0.hasPrefix("cd ") } && row("shop") == "ls" && row("disk/x", in: "disk/x") == "ls", "A row's words ask no disk on the network where it leads, also behind a link: \(rows.filter { !$0.hasPrefix("cd ") })")
        let rules = OutsideRules(project: place + "/shop", home: place + "/home")
        let asked = ["cp a \(place)/disk/a", "echo x > ../site/link/x/a", "cd ../disk && make", "cd nas && touch ../../disk/a", "git -C ../disk add a", "python3 \(place)/disk/x/run.py ../site/src/a"].map { OutsidePlaces.of($0, rules).all }
        check(asked.flatMap(\.self) == [place + "/site/src/a"] && OutsidePlaces.of("make", in: place + "/disk", rules).isEmpty, "Nor is one asked about after a command, or read for a script: \(asked.flatMap(\.self))")
        let mounts = FarDisk.mounts()
        check(mounts.allSatisfy { $0.hasPrefix("/") } && !mounts.contains("/") && !mounts.contains("/System/Volumes/Data") && !FarDisk.holds(place + "/site/src/a"), "This Mac's own disks are none of them: \(mounts.count)")
    }

    /// What happens between a command's end and macOS's answer.
    @MainActor static func outsideAfter(_ root: URL) async throws {
        let bench = OutsideBench(try await OutsideBench.world(root, "after"))
        bench.begin("t")
        bench.watch.macOS = { since, places in
            try? await Task.sleep(for: .milliseconds(50))
            await bench.write("lib/f1.txt")
            await bench.write("lib/person.txt")
            chmod(bench.place + "/lib/b.txt", 0o700)
            unlink(bench.place + "/lib/f2.txt")
            return await OutsideEvents.since(since, at: places)
        }
        try await bench.run("cd ../lib && make b && rm f3.txt")
        try await bench.end()
        check(bench.list() == "+lib/b.txt ~lib/f1.txt? -lib/f2.txt? -lib/f3.txt +lib/person.txt?", "What the person changes once a command is over, and before macOS has answered, isn't the chat's for certain: \(bench.list())")
    }

    /// More than is listed, or asked about.
    @MainActor static func outsideMany(_ root: URL) async throws {
        let bench = OutsideBench(try await OutsideBench.world(root, "many"))
        bench.begin("files")
        try await bench.run("cd ../notes && i=0; while [ $i -lt 1100 ]; do : > m$i; i=$((i+1)); done")
        try await bench.end()
        check(bench.said["files"]?.count == OutsideWatch.most && bench.missing["files"] == true, "Of very many files the first are listed, and the list says that there are more: \(bench.said["files"]?.count ?? 0), missing \(bench.missing["files"] ?? false)")
        for index in 0 ..< 70 { bench.write("lib/g\(index)") }
        try await Task.sleep(for: .seconds(1))
        bench.begin("names")
        try await bench.run("rm " + (0 ..< 70).map { "../lib/g\($0)" }.joined(separator: " "))
        try await bench.end()
        check(bench.said["names"]?.count == OutsidePlaces.most && bench.missing["names"] == true, "So it does where a command names more than are asked about: \(bench.said["names"]?.count ?? 0), missing \(bench.missing["names"] ?? false)")
        let rules = OutsideRules(project: bench.place + "/shop", home: bench.place + "/home"), names = (0 ..< 100).map { "../lib/g\($0)" }
        bench.write("shop/tools/many.py", names.map { "open('\($0)')\n" }.joined())
        let script = OutsidePlaces.of("python3 tools/many.py ../notes/out.txt", rules)
        check(!OutsidePlaces.of("rm " + names.prefix(OutsidePlaces.most).joined(separator: " "), rules).more && !OutsidePlaces.of("git -C ../lib add " + names.joined(separator: " "), rules).more
              && !script.more && script.named == [bench.place + "/notes/out.txt"], "But not for what lies in a folder that is asked about, or stands in a script's text, which takes no place from the command's own names: \(script.named.count)")
    }

    /// A command that exchanges very many files, as going to another branch does.
    @MainActor static func outsideFast(_ root: URL) async throws {
        let place = TurnUndo.real(root.path) + "/fast"
        try fm.createDirectory(atPath: place + "/lib", withIntermediateDirectories: true)
        var command = OutsideCommand(line: "git -C ../lib switch other", said: 0, began: Date(), from: (0, Date())), events: [OutsideEvents.Event] = []
        command.places = OutsidePlaces(named: [place + "/lib"])
        for index in 0 ..< 2_000 {
            let path = place + "/lib/new\(index)"
            var info = stat()
            guard fm.createFile(atPath: path, contents: nil), lstat(path, &info) == 0 else { throw UndoFault("no file could be made") }
            events.append(.init(path: path, flags: kFSEventStreamEventFlagItemCreated, id: 1, number: UInt64(info.st_ino)))
        }
        for index in 0 ..< 10_000 { events.append(.init(path: place + "/lib/old\(index)", flags: kFSEventStreamEventFlagItemRemoved, id: 1, number: UInt64.max - UInt64(index))) }
        command.ended = Date()
        var answer = OutsideCommand.Answer()
        let time = ContinuousClock().measure { answer = command.changes(events, OutsideRules(project: place + "/shop")) { _ in false } }
        check(answer.files.count == 12_000 && time < .seconds(8), "Two thousand new files and ten thousand gone ones are told apart in good time: \(answer.files.count) in \(time)")
    }

    /// A turn of very many commands, with one that goes on beside them from the first.
    @MainActor static func outsideLong(_ root: URL) async throws {
        let bench = OutsideBench(try await OutsideBench.world(root, "long"))
        bench.begin("t")
        bench.over(bench.say("cd ../lib && npm run dev", background: true))
        try await bench.answered()
        try await bench.shell("echo up > ../lib/early.txt")
        try await Task.sleep(for: .milliseconds(600))
        for _ in 0 ..< 120 { bench.over(bench.say("ls")) }
        try await bench.end()
        check(bench.list() == "+lib/early.txt?", "What a command in the background did before a hundred others is found at the turn's end: \(bench.list())")
    }

    #if !ALONE
    /// The same by the way a chat goes: its engine says what happens, and its lists have it, on the turn's card and after a new start too.
    @MainActor static func outsideWired(_ root: URL) async throws {
        let place = try await OutsideBench.world(root, "wired"), engine = FakeChatEngine(), copies = root.appendingPathComponent("Undo")
        func chat(_ session: String?) -> ChatSessionController {
            ChatSessionController(harness: "claude", folder: place + "/shop", model: "m", session: session, copies: UndoKeeper(copies)) { _ in engine }
        }
        func until(_ done: @MainActor () -> Bool) async throws {
            let end = ContinuousClock.now + .seconds(60)
            while !done() { if ContinuousClock.now > end { throw UndoFault("it did not come") }; try await Task.sleep(for: .milliseconds(10)) }
        }
        let one = chat("made-up-session")
        try await one.send("Go")
        try await until { one.busy && one.openTurn != nil }
        func command(_ id: String, _ line: String, _ work: @MainActor () throws -> Void) async throws {
            let input = String(decoding: try JSONSerialization.data(withJSONObject: ["command": line]), as: UTF8.self)
            await engine.say(.toolStarted(id: id, name: "Bash", kind: .execute, title: line), .toolInput(id: id, input))
            try await until { one.items.contains { $0.id == id } }
            try await Task.sleep(for: .milliseconds(300))
            try work()
            await engine.say(.toolFinished(id: id, output: "", failed: false))
        }
        try await command("r1", "echo x > ../notes/x.txt") { try Data("x".utf8).write(to: URL(fileURLWithPath: place + "/notes/x.txt")) }
        try await until { !one.standingParted.outside.isEmpty }
        let during = one.standingParted.outside.map(\.path)
        // The last one is known only after the turn's end.
        try await command("r2", "python3 tools/abs.py; rm ../lib/f1.txt") {
            try Data("{}".utf8).write(to: URL(fileURLWithPath: place + "/site/src/abs.json"))
            try fm.removeItem(atPath: place + "/lib/f1.txt")
        }
        await engine.say(.turnEnded(.endTurn, usage: nil))
        try await until { !one.busy && one.outside.open == 0 }
        let turn = one.turns.last?.id ?? ""
        _ = await one.undo.result(of: turn)
        func lists(_ chat: ChatSessionController) -> String {
            let short: (DiffModel) -> String = { ($0.created ? "+" : $0.deleted ? "-" : "~") + String($0.path.dropFirst(place.count + 1)) }
            return chat.standingParted.outside.map(short).sorted().joined(separator: " ") + " | " + chat.allChanges.maybe.map(short).sorted().joined(separator: " ")
        }
        let right = "+notes/x.txt -lib/f1.txt | +site/src/abs.json"
        check(during == [place + "/notes/x.txt"] && lists(one) == right, "A chat's lists have what its commands changed outside, while the turn runs and after it, and apart what may be its: \(lists(one))")
        check(one.standing.count == 2 && !one.standing.contains { $0.path.hasSuffix("abs.json") }, "What may be the chat's is in no number: \(one.standing.count)")
        let new = DiffModel(path: "photo.png", created: true), gone = one.undo.outsides.values.joined().filter { $0.kind == .deleted }.map(\.path)
        check(ChatReviewSheet.made(new, gone: gone) == "The chat made this file. It goes to the Trash." && ChatReviewSheet.made(DiffModel(path: "in/f1.txt", created: true), gone: gone) == "The chat may have moved this file here from \((place + "/lib" as NSString).abbreviatingWithTildeInPath). It goes to the Trash, not back there.",
              "Before a file goes to the Trash that may have come from outside, Review says so: \(gone.count)")
        await one.undo.store.outside(UUID(), [])
        let two = chat("made-up-session")
        two.load(ChatHistory(turns: one.turns))
        try await until { two.undo.known && !two.standingParted.outside.isEmpty }
        check(lists(two) == right, "And after a new start: \(lists(two))")
    }
    #endif
}
