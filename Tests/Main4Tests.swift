// The main checks, part 4: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    // MARK: Saves that land late

    /// A save lands a moment after it was asked for: within a millisecond as a rule, up to two seconds while
    /// the Terminal menu's helper holds the lock. Whatever was pressed in between has to stand.
    /// Harnesses: what is known of each, which ones oMLX finds, and the one a project uses.
    static func harnesses(_ temp: URL) async throws {
        // MARK: What is known of each

        let session = sample[0].id
        let claude = Harness.named("claude"), codex = Harness.named("codex"), claw = Harness.named("openclaw")
        check(claude.arguments(.new) == [] && claude.arguments(.continue) == ["--continue"] && claude.arguments(.resume) == ["--resume"]
              && claude.arguments(.resume, session: session) == ["--resume", session],
              "Claude Code: a new chat, the last one, its list, and one chat by its id")
        let open = Harness.named("opencode"), spoken = "ses_d8ca1c199ffem3B4urW3MF7Vn9"
        check(codex.arguments(.continue) == ["resume", "--last"] && codex.arguments(.resume) == ["resume"]
              && codex.arguments(.resume, session: session) == ["resume", session] && codex.arguments(.new, session: session) == nil
              && claude.arguments(.resume, session: "not-a-session") == nil && claude.arguments(.continue, session: session) == nil,
              "Codex goes on in its own words, and is handed one chat by its id in those words too")
        check(open.arguments(.resume) == nil && open.arguments(.continue) == ["--continue"] && open.arguments(.resume, session: spoken) == ["--session", spoken]
              && open.arguments(.resume, session: session) == nil && codex.arguments(.resume, session: spoken) == nil
              && open.lists && codex.lists && claude.lists && !claw.lists && Harness.named("hermes").lists && Harness.named("goose").lists && Harness.named("pi").lists,
              "OpenCode has no list of its own to open, but opens one chat by its id, which is not a UUID. So the window can offer a list for it")
        check(open.names(session: spoken) && !["", "ses_", "ses_abc", "ses-d8ca1c199ffem3B4urW3MF7Vn9", "xes_d8ca1c199ffem3B4urW3MF7Vn9", "ses_d8ca 1c199ffe",
                                             "ses_d8ca1c199ffe;id", "--help", "ses_" + String(repeating: "a", count: 61)].contains(where: OpenCodeStore.names)
              && codex.names(session: session) && !codex.names(session: "--last") && !claude.names(session: spoken),
              "What is handed to a harness as a conversation's id has the form that harness gives its ids")
        check(claw.arguments(.new) == [] && claw.arguments(.continue) == nil && claw.arguments(.resume) == nil
              && claw.arguments(.resume, session: session) == nil,
              "A harness without a way to go on, or without a list, has none, and one whose records are not read is handed no id")
        let hermes = Harness.named("hermes"), goose = Harness.named("goose"), copilot = Harness.named("copilot"), stamped = "20261216_101500_a1b2c3"
        check(Harness.named("pi").arguments(.resume, session: session) == ["--session", session] && hermes.arguments(.resume, session: stamped) == ["--resume", stamped]
              && copilot.arguments(.resume, session: session) == ["--resume=" + session] && copilot.arguments(.resume) == ["--resume"]
              && goose.arguments(.resume, session: "20261216_3") == ["--resume", "--session-id", "20261216_3"]
              && ["qwen", "omp", "vibe"].allSatisfy { Harness.named($0).arguments(.resume, session: session) == ["--resume", session] },
              "The others open one chat by its id in their own words. Copilot CLI's are one word, as its documentation writes them")
        check(hermes.arguments(.resume, session: session) == nil && goose.arguments(.resume, session: stamped) == nil && Harness.named("pi").arguments(.resume, session: stamped) == nil
              && goose.arguments(.resume) == nil && goose.arguments(.continue) == nil && hermes.arguments(.resume) == nil
              && HermesStore.names(stamped) && !HermesStore.names("20261216_101500_A1B2C3") && !HermesStore.names("cron_0123456789ab_20261216_101500")
              && !HermesStore.names(stamped + ";id") && !HermesStore.names("--resume") && !HermesStore.names("2026121_101500_a1b2c3")
              && GooseStore.names("20261216_3") && !GooseStore.names("20261216_") && !GooseStore.names("2026121_3") && !GooseStore.names("20261216_3 x")
              && !GooseStore.names("my-own-name"),
              "Hermes Agent's ids are the date and time and a few hex digits, and Goose's the day and a count. Nothing else is handed to them as one")
        check(!hermes.continuesHere && !copilot.continuesHere && claude.continuesHere && Harness.named("pi").continuesHere
              && Harness.known.map(\.short) == ["Claude", "Codex", "OpenCode", "OpenClaw", "Hermes", "Pi", "Vibe", "Copilot", "Qwen", "Oh My Pi", "Goose"],
              "Whose own Continue may take another folder's chat, and the short names the sidebar shows")
        let unknown = Harness.named("newcomer")
        check(unknown.name == "newcomer" && unknown.arguments(.new) == [] && unknown.arguments(.continue) == nil && unknown.minimum == nil
              && !unknown.tiered && !unknown.keepsTranscripts && unknown.installed,
              "One the launcher has not heard of can begin a new chat and nothing else")
        check(["claude", "codex", "a", "x_1", String(repeating: "a", count: 40)].allSatisfy(Harness.valid)
              && !["", "Codex", "1x", "_x", "co dex", "co-dex", "../claude", "--help", "claude\n", "codex;id", "čaj",
                   String(repeating: "a", count: 41), "claude_desktop", "codex_app", "dsh"].contains(where: Harness.valid),
              "A harness name is lower-case letters, digits and underscores, and not a desktop app")
        check(Harness.known.map(\.id) == ["claude", "codex", "opencode", "openclaw", "hermes", "pi", "vibe", "copilot", "qwen", "omp", "goose"]
              && Harness.known.allSatisfy { Harness.valid($0.id) && !$0.install.isEmpty && $0.installed }
              && Harness.known.filter(\.tiered).map(\.id) == ["claude"]
              && Harness.known.filter(\.keepsTranscripts).map(\.id) == ["claude", "codex", "opencode", "hermes", "pi", "vibe", "copilot", "qwen", "omp", "goose"]
              && Harness.known.filter(\.reportsSession).map(\.id) == ["claude", "codex", "opencode"]
              && Harness.known.filter { !$0.opens.isEmpty } == Harness.known.filter(\.keepsTranscripts)
              && Harness.named("hermes").minimum == 65536 && claude.minimum == 49152 && codex.minimum == nil,
              "The known harnesses, each with how it is installed and what it needs of a model")

        // MARK: What oMLX lists

        let printed = [
            "Last login: Mon Dec 14 10:00:00 on ttys001",
            "Available integrations:",
            "  claude       Claude Code (installed)",
            "  claude_desktop Claude Desktop (installed)",
            "  codex        Codex CLI (not installed)",
            "  codex_app    Codex App (installed)",
            "  dsh          DeepSeek Harness (not installed)",
            "  newcomer     Brand New (v2) (installed)",
            "  codex        Codex Again (installed)",
            "  Bad-Name     Nope (installed)",
            "  lonely (installed)",
            "claude       No indent (installed)",
            "  hermes       Hermes Agent (installed) and more",
            "  pi           \u{1B}[31mPi (installed)",
            "  opencode     " + String(repeating: "x", count: 61) + " (installed)",
            "  vibe         Mistral Vibe (not installed)",
        ].joined(separator: "\r\n")
        let read = Harness.parse(printed)
        check(read.map(\.id) == ["claude", "codex", "newcomer", "vibe"] && read.map(\.installed) == [true, false, true, false]
              && read.map(\.name) == ["Claude Code", "Codex CLI", "Brand New (v2)", "Mistral Vibe"],
              "oMLX's list is read line by line: the desktop apps, a repeated name and a line that is not of the list are passed over")
        check(read[1].continues == ["resume", "--last"] && read[2].continues.isEmpty && read[3].install == "uv tool install mistral-vibe"
              && Harness.parse("").isEmpty && Harness.parse("zsh: command not found: omlx-cli\n").isEmpty,
              "What a listed harness can be asked for is the launcher's own knowledge, and its name is oMLX's")

        let tools = temp.appendingPathComponent("harness-tools")
        try fm.createDirectory(at: tools, withIntermediateDirectories: false)
        func tool(_ name: String, _ body: String) throws -> String {
            let url = tools.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            return url.path
        }
        let lister = try tool("lister", #"""
        [ "$1 $2" = "launch list" ] || exit 9
        echo "  pi           Pi (installed)" >&2
        printf 'Available integrations:\n  claude       Claude Code (installed)\n  codex        Codex CLI (%s)\n' "${CODEX:-not installed}"
        [ -t 0 ] && echo "  vibe         Mistral Vibe (installed)"
        pwd
        exit 3
        """#)
        func leftovers() -> Set<String> {
            Set(((try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("Shellstar-harnesses-") })
        }
        let before = leftovers()
        let plain = ["PATH": "/usr/bin:/bin", "HOME": tools.path]
        let first = await Harness.list([lister, "launch", "list"], environment: plain)
        check(first?.map(\.id) == ["claude", "codex"] && first?[1].installed == false && first?[1].name == "Codex CLI",
              "Asking oMLX: what it prints is the list, whatever it says beside it and however it ends")
        var told = plain
        told["CODEX"] = "installed"
        let second = await Harness.list(["/bin/sh", "-c", "exec \"$@\"", "sh", lister, "launch", "list"], environment: told)
        check(second?.map(\.installed) == [true, true], "It is asked through a shell, with the environment a chat would get")
        let none = [await Harness.list([lister, "launch"], environment: plain), await Harness.list(["lister", "launch", "list"], environment: plain),
                    await Harness.list([], environment: plain), await Harness.list([tools.path + "/absent", "launch", "list"], environment: plain),
                    await Harness.list([tools.path, "launch", "list"], environment: plain)]
        check(none.allSatisfy { $0 == nil }, "No list, a relative or a missing program, or a folder in its place: nothing is known")
        let slow = try tool("slow", "printf '  claude       Claude Code (installed)\\n'\nexec sleep 30")
        let behind = try tool("behind", "printf '  claude       Claude Code (installed)\\n'\nsleep 3 &\nexit 0")
        let clock = ContinuousClock()
        var began = clock.now
        let late = await Harness.list([slow], environment: plain, patience: .milliseconds(400))
        let waited = clock.now - began
        began = clock.now
        let left = await Harness.list([behind], environment: plain)
        check(late?.map(\.id) == ["claude"] && waited >= .milliseconds(300) && waited < .seconds(8),
              "A program that does not end is ended, and what it had printed counts")
        check(left?.map(\.id) == ["claude"] && clock.now - began < .seconds(2), "A program it leaves behind does not hold up the answer")
        // The temporary folder is the whole account's, and other programs ask the same at the same time: the checks'
        // other processes do when Tests/run.sh runs them side by side. Theirs go when their answers come, within the
        // 10 seconds a program is given; what these questions left would stay.
        let fresh = leftovers().subtracting(before), deadline = Date(timeIntervalSinceNow: 12)
        while !fresh.isDisjoint(with: leftovers()) && Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        check(fresh.isDisjoint(with: leftovers()), "Nothing of the question is left in the temporary folder")

        // MARK: A project's own

        let store = Store(temp.appendingPathComponent("harness-settings"))
        try store.setChatPlace(.terminal)
        var paths: [String] = []
        for (index, name) in ["One", "Two", "Three"].enumerated() {
            let url = temp.appendingPathComponent("Harnesses/" + name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try store.record(url.path, time: 300 - index, limit: 10)
            try store.assign(url.path, model: large)
            paths.append(url.path)
        }
        let one = paths[0], two = paths[1], three = paths[2]
        check(store.harnesses().isEmpty && store.tool == "claude", "Until one is chosen, a project's harness is Claude Code")
        try store.assign(one, harness: "codex")
        try store.assign(two, harness: "hermes")
        check(store.harnesses() == [one: "codex", two: "hermes"] && store.assignments() == [one: large, two: large, three: large]
              && fm.fileExists(atPath: store.file(Store.harnesses).path), "The harness is saved per project, in a file of its own")
        try store.assign(one, harness: nil)
        check(store.harnesses() == [two: "hermes"], "Without a name the project's choice is taken out")
        var turned = 0
        for wrong in ["Codex", "codex_app", "claude_desktop", "dsh", "../x", "--help", "", "a b"] {
            do { try store.assign(one, harness: wrong) } catch LauncherError.invalid { turned += 1 }
        }
        do { try store.assign("relative", harness: "codex") } catch LauncherError.invalid { turned += 1 }
        check(turned == 9 && store.harnesses() == [two: "hermes"], "A name oMLX could not take, a desktop app and a relative folder are not saved")
        try Data(#"{"/a":"codex","/b":"Codex","/c":"claude_desktop","/d":"--help"}"#.utf8).write(to: store.file(Store.harnesses))
        check(store.harnesses() == ["/a": "codex"], "A name in the file that oMLX could not take counts as no choice")
        try Data("{oops".utf8).write(to: store.file(Store.harnesses))
        check(store.harnesses().isEmpty, "A damaged harness file counts as empty")
        try store.assign(two, harness: "hermes")
        let aside = try fm.contentsOfDirectory(atPath: store.dir.path).filter { $0.hasPrefix("project-harnesses.damaged-") }
        check(aside.count == 1 && (try? Data(contentsOf: store.dir.appendingPathComponent(aside.first ?? "-"))) == Data("{oops".utf8)
              && store.harnesses() == [two: "hermes"], "It is set aside before a new one takes its place")
        try store.assign(two, harness: nil)
        for (written, read) in [("codex", "codex"), ("Codex App", "claude"), ("codex_app", "claude"), ("--help", "claude"), ("pi", "pi")] {
            try "TOOL=\"\(written)\"\n".write(to: store.file("config"), atomically: true, encoding: .utf8)
            check(store.tool == read, "TOOL in the config: \(written) is \(read)")
        }
        try fm.removeItem(at: store.file("config"))

        // MARK: The models each one takes

        let sizes = Data(#"""
        {"final_ceiling":0,"models":[
          {"id":"wide","model_type":"llm","loaded":true,"max_context_window":65536},
          {"id":"middle","model_type":"llm","max_context_window":57344},
          {"id":"narrow","model_type":"llm","max_context_window":32768}
        ]}
        """#.utf8)
        var tiers = LocalSettings()
        tiers.roles = [("Haiku", "middle")]
        func notes(_ catalog: Catalog) -> [String] {
            ["wide", "middle", "narrow"].map { id in
                catalog.model(id).map { "\($0.limit ?? 0)" + ($0.blocked ? " " + $0.reason : "") } ?? "-"
            }
        }
        let forClaude = try Catalog.parse(sizes, tool: "claude", settings: tiers, defaultID: "wide")
        let forHermes = try Catalog.parse(sizes, tool: "hermes", settings: tiers, defaultID: "wide")
        let forCodex = try Catalog.parse(sizes, tool: "codex", settings: tiers, defaultID: "wide")
        check(notes(forClaude) == ["57344", "57344", "32768 Requires 48K"] && forClaude.model("wide")?.reason == "Haiku limit" && forClaude.tool == "claude",
              "Claude Code: every model fits beside the tier models, and needs 48K")
        check(notes(forHermes) == ["65536", "57344 Requires 64K", "32768 Requires 64K"] && forHermes.tool == "hermes" && forHermes.issue.isEmpty,
              "Hermes takes no model under 64K, and knows no tier models")
        check(notes(forCodex) == ["65536", "57344", "32768"] && forCodex.tool == "codex", "A harness without a minimum takes them all")
        var changed = forClaude
        if let index = changed.models.firstIndex(where: { $0.id == "middle" }) { changed.models[index].loaded = true }
        let turnedOver = changed.adapted(to: "hermes")
        check(notes(turnedOver) == notes(forHermes) && turnedOver.tool == "hermes" && turnedOver.model("middle")?.loaded == true
              && notes(turnedOver.adapted(to: "claude")) == notes(forClaude) && turnedOver.adapted(to: "claude").model("middle")?.loaded == true,
              "The same answer is read again for another harness, with what was loaded since")
        check(Catalog(state: .offline).adapted(to: "hermes").tool == "claude" && notes(forClaude.adapted(to: "claude")) == notes(forClaude),
              "Without an answer to read again, or for the same harness, the list stays as it is")

        // MARK: In the window

        try store.assign(one, harness: nil)
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var services = inert
        let there = Shared(true)
        services.present = { _ in there.get() }
        services.harnesses = { command, environment in
            // On oMLX the app's helper lists the harnesses oMLX has no integration for. Those questions are kept apart.
            if command.contains("--run") {
                ownSurveys.withLock { $0.append(command) }
                return ownFound.withLock { $0 }
            }
            surveys.withLock { $0.append((command, environment)) }
            return found.withLock { $0 }
        }
        var setup = ChatSetup()
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": temp.path, "PATH": "/usr/bin:/bin", "SHELLSTAR_EMBEDDED": "1", "TERM_PROGRAM": "Apple_Terminal", "SHELLSTAR_KEEP": "kept"]
        var commands: [[String]] = []
        let window = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in result },
                                 services: services, setup: setup)
        window.catalog = result
        window.reload()
        func project(_ path: String) -> Project { window.projects.first { $0.path == path } ?? Project(path: path) }
        window.select(project(one))
        check(window.tool == "claude" && window.harness.name == "Claude Code" && window.harnesses.map(\.id) == Harness.known.map(\.id)
              && window.harnesses.allSatisfy(\.installed), "Until oMLX has been asked, every known harness can be chosen")
        await window.survey()
        let question = surveys.withLock { $0.last }
        check(question?.command == ["/bin/sh", "-c", "exec \"$@\"", "sh", temp.appendingPathComponent("omlx-cli").path, "launch", "list"]
              && question?.environment["SHELLSTAR_EMBEDDED"] == nil && question?.environment["TERM_PROGRAM"] == "Shellstar"
              && question?.environment["SHELLSTAR_KEEP"] == "kept" && question?.environment["PATH"] == "/usr/bin:/bin"
              && question?.environment["PYTHONSAFEPATH"] == "1",
              "oMLX is asked through the shell a chat starts in, with a chat's environment, and takes no module from the folder")
        check(window.harnesses.map(\.id) == Harness.known.map(\.id), "When oMLX cannot be asked, the known ones stay")
        let listing = ["  claude  Claude Code (installed)", "  codex  Codex CLI (installed)", "  opencode  OpenCode (not installed)",
                       "  openclaw  OpenClaw (installed)", "  hermes  Hermes Agent (installed)", "  vibe  Mistral Vibe (not installed)"]
        found.withLock { $0 = Harness.parse(listing.joined(separator: "\n")) }
        await window.survey()
        check(window.harnesses.map(\.id) == ["claude", "codex", "opencode", "openclaw", "hermes", "vibe"]
              && window.harness("codex").name == "Codex CLI" && !window.harness("opencode").installed && window.harness("hermes").installed,
              "Then the choice is what oMLX lists, with what it found")
        check(ownSurveys.withLock { $0.last } == ["/bin/sh", "-c", "exec \"$@\"", "sh", Engines.helper, "--run", "omlx", "launch", "list"],
              "Once oMLX has answered, the app's helper is asked which of the harnesses that oMLX has no integration for are there")
        ownFound.withLock { $0 = Harness.parse("  codex  Codex (installed)\n  newcomer  Newcomer (not installed)") }
        await window.survey()
        check(window.harnesses.map(\.id) == ["claude", "codex", "opencode", "openclaw", "hermes", "vibe", "newcomer"]
              && window.harness("codex").name == "Codex CLI" && !window.harness("newcomer").installed,
              "What the helper lists comes after oMLX's own, which keeps its word for a harness both list")
        ownFound.withLock { $0 = nil }
        await window.survey()

        window.pickHarness("opencode")
        await window.settled()
        check(window.installRequest?.id == "opencode" && window.installRequest?.install == "curl -fsSL https://opencode.ai/install | bash"
              && store.harnesses().isEmpty && window.tool == "claude", "One that is not installed is not chosen: the window says how to install it")
        let asked = surveys.withLock { $0.count }
        window.dismissInstall()
        let again = await until { surveys.withLock { $0.count } == asked + 1 }
        check(again && window.installRequest == nil, "Putting that away asks oMLX again, in case it was installed meanwhile")

        window.pickHarness("codex")
        await window.settled()
        check(store.harnesses() == [one: "codex"] && window.tool == "codex" && window.catalog.tool == "codex"
              && window.enabled(.newChat) && window.enabled(.continueChat) && window.enabled(.resume), "A choice is saved for the selected project")
        window.perform(.continueChat)
        await window.settled()
        window.launch("new")
        await window.settled()
        check(commands == [["--native", "continue", one, large, "codex"], ["--native", "new", one, large, "codex"]] && window.screen == .projects,
              "Its chats start with that harness")
        window.perform(.resume)
        await window.settled()
        check(window.screen == .chats && commands.count == 2, "Codex keeps a list the launcher reads, so Resume lists its chats in the window")
        window.show(.projects)
        window.launch("resume")
        await window.settled()
        check(commands.last == ["--native", "resume", one, large, "codex"] && commands.count == 3, "and Codex's own list is a chat away")

        window.select(project(two))
        check(window.tool == "claude" && window.catalog.tool == "claude" && window.harness(in: one).id == "codex"
              && window.catalog.model("mini")?.reason == "Requires 48K", "Another project keeps its own")
        window.perform(.resume)
        await window.settled()
        check(window.screen == .chats && commands.count == 3, "For Claude Code, Resume lists the chats in the window")
        window.show(.projects)
        window.pickHarness("hermes")
        await window.settled()
        check(window.catalog.tool == "hermes" && window.catalog.model("mini")?.reason == "Requires 64K" && window.catalog.model(large)?.blocked == false
              && store.harnesses() == [one: "codex", two: "hermes"], "The model list says what the chosen harness takes")
        window.select(project(one))
        check(window.catalog.tool == "codex" && window.catalog.model("mini")?.blocked == false,
              "and follows the selection from one project's harness to another's")

        window.select(project(three))
        window.pickHarness("openclaw")
        await window.settled()
        let others = await until { window.chats.map(\.key) == sample.map { "claude/" + $0.id } }
        check(others && window.enabled(.newChat) && !window.enabled(.continueChat) && window.enabled(.resume),
              "A harness without a way to go on offers only a new chat, and the folder's chats of other harnesses to go on with")
        window.launch("continue")
        await window.settled()
        check(window.notice == "OpenClaw cannot continue a chat from the launcher." && commands.count == 3, "Asked for it anyway, it says so and starts nothing")
        window.pickHarness("claude")
        await window.settled()
        check(window.notice.isEmpty && store.harnesses()[three] == "claude" && window.enabled(.continueChat), "Another harness takes that note away")

        try store.assign(three, harness: "vibe")
        window.reload()
        window.select(project(three))
        window.launch("new")
        await window.settled()
        check(window.tool == "vibe" && window.installRequest?.id == "vibe" && commands.count == 3,
              "A project whose harness is not installed starts nothing, and says how to install it")
        found.withLock { $0 = Harness.parse(listing.joined(separator: "\n").replacingOccurrences(of: "Vibe (not installed)", with: "Vibe (installed)")) }
        await window.survey()
        check(window.installRequest == nil && window.harness.installed, "Once oMLX finds it, the note goes by itself")

        try store.assign(three, harness: "newcomer")
        window.reload()
        window.select(project(three))
        check(window.harnesses.first?.id == "newcomer" && window.harnesses.count == 7 && window.enabled(.newChat) && !window.enabled(.continueChat),
              "A project's harness that oMLX does not list is still its choice")
        window.launch("new")
        await window.settled()
        check(commands.last == ["--native", "new", three, large, "newcomer"], "and is started as oMLX starts it")

        // Block Internet is a sandbox only the window's chats start in, and these go to Terminal.
        let handed = commands.count
        window.setNetworkPolicy(NetworkPolicy(quietNewChats: true, blockNewChats: true))
        window.launch("new")
        await window.settled()
        check(commands.count == handed && window.notice == PickerState.unblocked && window.notice.contains("Choose This Window for chats"),
              "A chat that is to be kept off the internet is not handed to Terminal, and the window says why")
        window.setNetworkPolicy(NetworkPolicy(quietNewChats: true))
        window.launch("new")
        await window.settled()
        check(commands.count == handed + 1, "With Quiet, which protects nothing, it goes")
        window.setNetworkPolicy(NetworkPolicy())

        try store.assign(three, harness: nil)
        try "TOOL=\"codex\"\n".write(to: store.file("config"), atomically: true, encoding: .utf8)
        window.reload()
        window.select(project(three))
        check(window.tool == "codex" && window.harness(in: two).id == "hermes" && window.catalog.tool == "codex",
              "A project without a choice uses the harness named in the config")
        let lines = TerminalApp.snapshot(result, store)
        check(lines.contains("uses\t\(one)\tcodex") && lines.contains("uses\t\(two)\thermes") && lines.filter { $0.hasPrefix("uses\t") }.count == 2,
              "The snapshot tells the Terminal menu each project's harness")

        // MARK: The harness for new projects, and what a first start shows

        /// Asks oMLX until the window has what `done` looks for. A question that is already on its way is waited for.
        func surveyed(_ list: [Harness]?, _ done: () -> Bool) async -> Bool {
            found.withLock { $0 = list }
            return await until {
                if done() { return true }
                Task { await window.survey() }
                return false
            }
        }
        let some = Harness.parse(listing.joined(separator: "\n"))
        check(await surveyed(some) { window.harness("hermes").installed && !window.harness("vibe").installed }, "oMLX lists them again")
        window.setDefaultHarness("hermes")
        await window.settled()
        check(window.fallbackTool == "hermes" && store.tool == "hermes" && window.tool == "hermes" && window.catalog.tool == "hermes"
              && window.harness(in: one).id == "codex" && (try? String(contentsOf: store.file("config"), encoding: .utf8)) == "TOOL=\"codex\"\n"
              && (try? String(contentsOf: store.file("harness"), encoding: .utf8)) == "hermes\n",
              "A harness chosen for new projects is saved in a file of its own, goes before the config's, and leaves a project's own choice alone")
        window.setDefaultHarness("vibe")
        await window.settled()
        check(window.fallbackTool == "hermes" && store.tool == "hermes" && window.installRequest?.id == "vibe",
              "One that is not installed is not taken for new projects either: the window says how to install it")
        window.dismissInstall()
        window.showInstall(window.harness("hermes"))
        check(window.installRequest == nil, "There is nothing to say about installing one that is installed")
        window.showInstall(window.harness("opencode"))
        check(window.installRequest?.id == "opencode", "Any harness that is missing can be asked about")
        window.dismissInstall()
        for bad in ["claude_desktop\n", "Not A Name\n", "../x\n", ""] {
            try bad.write(to: store.file("harness"), atomically: true, encoding: .utf8)
            check(store.tool == "codex", "A saved name that oMLX could not take is passed over for the config's · \(bad.debugDescription)")
        }
        check((try? store.setTool("Not A Name")) == nil && (try? store.setTool("codex_app")) == nil && store.tool == "codex",
              "And no such name is saved")
        try fm.removeItem(at: store.file("harness"))
        window.reload()

        func needs(_ catalog: Catalog, starting: Bool = false, absent: Bool = false, _ listed: [Harness]?, standard: String = "claude") -> [String] {
            Requirement.list(catalog: catalog, starting: starting, absent: absent, listed: listed, standard: Harness.named(standard))
                .map { "\($0.text)|\($0.met)|\($0.remedy)" }
        }
        let usable = result.models.filter { !$0.blocked }, inMemory = usable.filter(\.loaded).count
        let missing = Harness.known.map { item -> Harness in var item = item; item.installed = false; return item }
        precondition(!usable.isEmpty && inMemory > 0)
        check(needs(result, some) == ["Running|true|none", "Claude Code and 3 more|true|none", "\(usable.count) available · \(inMemory) loaded|true|none"]
              && Requirement.list(catalog: result, listed: some, standard: Harness.named("claude")).map(\.title) == ["oMLX", "Harness", "Models"],
              "With oMLX running, a harness and a model, a first start has nothing to ask for")
        check(needs(Catalog(state: .offline), missing) == ["Not running|false|start", "None installed|false|install", "Waiting for oMLX|false|none"],
              "Without a harness the window says so and offers how to install one, and oMLX that does not run can be started")
        check(needs(Catalog(state: .offline), absent: true, nil) == ["Not installed|false|download", "Needs oMLX|false|none", "Waiting for oMLX|false|none"],
              "Without oMLX itself the window says where to get it, and claims no harness")
        check(needs(Catalog(state: .invalid), absent: true, nil)[0] == "Not installed|false|download"
              && needs(Catalog(state: .invalid), nil)[0] == "Check oMLX settings and server response|false|none",
              "Another program that answers at oMLX's port is not taken for an oMLX that needs its settings looked at")
        // Whatever keeps every model from being chosen is said with what to do about it, on each engine.
        func model(_ limit: Int, blocked: Bool = true) -> Model {
            Model(id: "small", alias: "", loaded: false, loading: false, favorite: false, limit: limit, reason: "Requires 48K", blocked: blocked, estimated: false)
        }
        func lacking(_ kind: EngineKind, _ state: Catalog.State, _ models: [Model] = [], tool: String = "claude") -> Catalog {
            Catalog(state: state, models: models, tool: tool, engine: kind.name)
        }
        check(lacking(.omlx, .empty).need == "oMLX lists no chat model. Download one in oMLX. Claude Code needs one with a context window of 48K or more."
              && lacking(.omlx, .empty, tool: "codex").need == "oMLX lists no chat model. Download one in oMLX."
              && lacking(.ollama, .empty).need.contains("ollama pull") && lacking(.endpoint, .empty).need.contains("server")
              && EngineKind.allCases.allSatisfy { lacking($0, .empty).lacksModel && lacking($0, .empty).message == $0.name + " lists no chat model" },
              "An engine without a model says where one comes from, and what the harness asks of it")
        check(lacking(.omlx, .ready, [model(32768), model(16384)]).need == "Claude Code needs a context window of 48K, and the longest here is 32K. "
                + "Download a model with more, raise the window in oMLX's settings, or choose another harness."
              && needs(lacking(.omlx, .ready, [model(32768)]), nil)[2] == "None that fit|false|model"
              && lacking(.omlx, .ready, [model(32768), model(65536, blocked: false)]).need.isEmpty && result.need.isEmpty
              && !lacking(.omlx, .offline).lacksModel && lacking(.omlx, .offline).need.isEmpty,
              "Models that are all too small for the harness say by how much, and the ways out; nothing is said while one can be used")
        check(needs(Catalog(state: .offline), starting: true, missing)[0] == "Starting…|false|none"
              && needs(Catalog(state: .checking), nil)[0] == "Checking…|false|none"
              && needs(Catalog(state: .auth), nil)[0] == "Check the oMLX API key|false|none"
              && needs(Catalog(state: .empty), nil) == ["Running|true|none", "Claude Code|true|none", "None yet|false|model"],
              "What oMLX is doing is said in the window's own words, and a server without models needs one")
        check(NotificationStatus.of(.unknown, appOn: true) == nil
              && NotificationStatus.of(.notAsked, appOn: true) == NotificationStatus(text: "", on: false, remedy: .allow)
              && NotificationStatus.of(.allowed, appOn: true) == NotificationStatus(text: "On", on: true, remedy: .none)
              && NotificationStatus.of(.denied, appOn: true) == NotificationStatus(text: "Off in System Settings", on: false, remedy: .systemSettings)
              && NotificationStatus.of(.allowed, appOn: false)?.remedy == .turnOn && NotificationStatus.of(.denied, appOn: false)?.remedy == .turnOn,
              "A first start says whether chats can notify: Allow… before macOS has asked, System Settings where leave was refused, Turn On where the app's own switch is off")
        check(needs(result, some, standard: "vibe")[1] == "Mistral Vibe is not installed|false|install"
              && needs(result, Harness.parse("  claude  Claude Code (installed)\n  codex  Codex (not installed)"))[1] == "Claude Code|true|none",
              "The harness that new projects start with has to be one of those installed")

        check(window.fallbackTool == "codex" && window.requirements[1] == Requirement(kind: .harness, text: "Codex CLI and 3 more", met: true),
              "The window's list is read from what it knows, with the harness that new projects start with")
        there.set(false)
        check(await surveyed(nil) { window.absent } && window.requirements[1] == Requirement(kind: .harness, text: "Needs oMLX", met: false)
              && window.requirements[0].met, "When oMLX's tool is not where it is looked for, the window knows that it cannot ask")
        let listings = surveys.withLock { $0.count }
        await window.noticeInstall()
        check(window.absent && surveys.withLock { $0.count } == listings, "While the tool is not there, the window does not keep asking for the list")
        there.set(true)
        found.withLock { $0 = missing }
        await window.noticeInstall()
        await window.noticeInstall()
        check(!window.absent && surveys.withLock { $0.count } == listings + 1 && window.requirements[1].text == "None installed",
              "Once oMLX is installed, the window asks it by itself, once")
        check(await surveyed(missing) { !window.absent && window.requirements[1].remedy == .install }
              && window.requirements[1].text == "None installed" && !window.harness.installed,
              "And when oMLX finds no harness at all, the window says that none is installed")
        surveys.withLock { $0 = [] }
        found.withLock { $0 = nil }
    }

    static func late(_ temp: URL, catalog: Catalog) async throws {
        let store = Store(temp.appendingPathComponent("late-settings"))
        // These checks follow a launch to the hand-off, so chats go to Terminal here. See `run`.
        try store.setChatPlace(.terminal)
        var paths: [String] = []
        for (index, name) in ["A", "B", "C"].enumerated() {
            let url = temp.appendingPathComponent("Late/" + name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try store.record(url.path, time: 300 - index, limit: 10)
            paths.append(url.path)
        }
        let a = paths[0], b = paths[1], c = paths[2]
        var commands: [[String]] = []
        let window = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in catalog },
                                 services: inert)
        window.catalog = catalog
        window.reload()
        // A key, without waiting for what it started.
        func press(_ letter: String, _ code: UInt16 = 0) {
            _ = window.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                            characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!)
        }
        func project(_ path: String) -> Project { window.projects.first { $0.path == path } ?? Project(path: path) }
        func listed() -> [String] { window.projects.map(\.path) }

        // Pin on A, Down to B and Change Model, all before the pin is saved.
        window.select(project(a))
        window.perform(.pin)
        press("", 125)
        window.perform(.changeModel)
        await window.settled()
        check(window.path == b && window.screen == .models && listed().first == a && window.projects[0].pinned,
              "A pin that lands after the selection moved on leaves it, and the sheet opened since, where they are")
        press("\r", 36)
        await window.settled()
        check(store.assignments() == [b: large] && window.screen == .projects && commands.isEmpty,
              "Return in that sheet saves the model for the project the sheet is for")
        window.edit(project(c), remove: false)
        await window.settled()
        check(window.path == c && project(c).pinned, "With nothing pressed in between, pinning a row still selects it")

        // The chats of a folder take as long to read as its transcripts are large.
        let held = Shared(true)
        let slow = PickerState(store: store, handoff: { _ in }, chats: { folder in
            while held.get() { Thread.sleep(forTimeInterval: 0.005) }
            return folder == a ? sample : []
        }, fetch: { _, _ in catalog }, services: inert)
        slow.catalog = catalog
        slow.reload()
        slow.select(project(a))
        check(slow.readingChats && slow.chatOptions.isEmpty, "While a folder's chats are read, an empty list does not say that it has none")
        held.set(false)
        check(await until { !slow.readingChats } && slow.chatOptions.count == sample.count, "Then its chats are there")
        slow.select(project(b))
        check(await until { !slow.readingChats } && slow.chatOptions.isEmpty, "Of a folder without any it is said once they were looked for")

        // A model picked in place, then Resume before it is saved.
        window.select(project(a))
        window.pickModel(medium)
        window.perform(.resume)
        await window.settled()
        check(window.screen == .chats && window.saved[a] == medium && store.assignments()[a] == medium,
              "A model that is saved after the chat list opened does not close it")
        window.show(.projects)

        // Another model for A, then C and New Chat before it is saved. C has no model, so its sheet opens with a launch pending.
        window.pickModel(large)
        window.select(project(c))
        window.launch("new")
        await window.settled()
        check(window.screen == .models && window.pendingLaunch && window.path == c && store.assignments()[a] == large && commands.isEmpty,
              "Nor does it close the model sheet of another project, or drop the launch that sheet is for")
        press("\r", 36)
        await window.settled()
        check(commands == [["--native", "new", c, large, "claude"]] && window.screen == .projects && store.assignments()[c] == large,
              "That launch then goes on with the model picked in the sheet")
        window.saved[c] = "removed-model"
        window.launch("new")
        press("", 125)
        press("\r", 36)
        press("", 53)
        await window.settled()
        check(commands.count == 1 && window.screen == .projects && !window.pendingLaunch && store.assignments()[c] == medium,
              "Escape before the model is saved stops the launch, and the model is saved all the same")

        // Remove C. When that is done, remove B and take it back before B's removal has landed.
        window.edit(project(c), remove: true)
        await window.settled()
        window.select(project(b))
        window.edit(project(b), remove: true)
        window.undo()
        await window.settled()
        check(try listed() == [a, b] && store.projects().map(\.path) == [a, b] && window.path == b && !window.undoManager.canUndo
              && window.notice.isEmpty, "Undo before a removal has landed undoes that removal, not the one before it")
        window.edit(project(b), remove: true)
        await window.settled()
        // Only A is left, so Down stays on it. It is a choice all the same.
        window.undo()
        press("", 125)
        await window.settled()
        check(listed() == [a, b] && window.path == a, "A project that comes back does not take the selection from one chosen meanwhile")
        // A removal that lands after a sheet has opened shows its notice, and the Undo link, in that sheet.
        window.edit(project(b), remove: true)
        window.show(.models)
        await window.settled()
        let offered = window.offersUndo && window.screen == .models && listed() == [a]
        window.undo()
        await window.settled()
        check(offered && listed() == [a, b] && window.path == a && window.screen == .models && window.notice.isEmpty
              && !window.undoManager.canUndo,
              "Undo from a sheet restores the project, takes its notice away and leaves the sheet with the project it is for")
        window.show(.projects)
    }

    // MARK: The app delegate

    /// The delegate as it runs in the app, with the checks' application object. Its windows are made and never
    /// shown: what would put one on screen is replaced and only written down.
    static func application(_ temp: URL, catalog: Catalog) async throws {
        guard let app = NSApp as? TestApp else { fatalError("FAILED: The checks must not use the real application object") }
        let dir = temp.appendingPathComponent("desk-settings"), store = Store(dir)
        var paths: [String] = []
        for (index, name) in ["One", "Two", "Three", "Four"].enumerated() {
            let url = temp.appendingPathComponent("Desk/" + name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            if index < 2 { try store.record(url.path, time: 200 - index, limit: 10) }
            paths.append(url.path)
        }
        let asked = Shared(0)
        func state(_ store: Store) -> PickerState {
            PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in asked.update { $0 += 1 }; return catalog },
                        services: inert)
        }
        func wait(until done: () -> Bool) async throws {
            for _ in 0 ..< 500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        }
        // This copy keeps no item in the menu bar, so the app is its window. The other way is checked with the chats.
        try store.setMenuBar(false)
        let desk = state(store), delegate = AppDelegate(forceWindow: true, state: desk)
        var fronted: [NSWindow] = [], launches: [Bool] = []
        delegate.front = { fronted.append($0); launches.append($1) }
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        guard let window = fronted.first else { fatalError("FAILED: The app delegate makes a window") }
        check(fronted.count == 1 && !window.isVisible && window.delegate === delegate && desk.projects.map(\.path) == [paths[0], paths[1]],
              "The app delegate makes one window and lists the projects in it")

        // Edit > Undo and Command-Z, found the way AppKit finds them: from the first responder up the chain.
        let undo = Selector(("undo:"))
        guard let item = app.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first(where: { $0.action == undo })
            else { fatalError("FAILED: The Edit menu has Undo") }
        func responder() -> NSResponder? {
            var next: NSResponder? = window.firstResponder
            while let candidate = next, !candidate.responds(to: undo) { next = candidate.nextResponder }
            return next
        }
        func offered() -> Bool { (responder() as? NSMenuItemValidation)?.validateMenuItem(item) == true }
        check(!offered() && item.title == "Undo", "With nothing removed, Edit > Undo is disabled")
        desk.select(Project(path: paths[1]))
        desk.perform(.remove)
        await desk.settled()
        check(desk.projects.map(\.path) == [paths[0]] && offered() && item.title == "Undo Remove from History",
              "After a removal, Edit > Undo in the window is enabled and says what it undoes")
        let sent = responder()?.tryToPerform(undo, with: item) == true
        await desk.settled()
        check(sent && desk.projects.map(\.path) == [paths[0], paths[1]] && desk.path == paths[1] && !offered() && item.title == "Undo",
              "Edit > Undo, sent as Command-Z sends it, brings the project back")

        // The Terminal menu opens the app again when a session ends. A copy that is still running hears only "reopen".
        try store.record(paths[2], time: 300, limit: 10)
        let before = asked.get()
        check(delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false) && fronted.count == 2 && fronted[1] === window
              && desk.projects.first?.path == paths[2], "Reopening brings the window forward and reads the lists again at once")
        try await wait { asked.get() > before }
        check(asked.get() > before, "It asks oMLX again as well")
        // In Terminal mode a copy has no window while it hands over to Terminal. The reopen asks for one all the same.
        let quiet = Store(temp.appendingPathComponent("idle-settings"))
        try quiet.setTerminal(true)
        let idle = AppDelegate(forceWindow: false, state: state(quiet))
        idle.front = { fronted.append($0); launches.append($1) }
        check(idle.applicationShouldHandleReopen(app, hasVisibleWindows: false) && fronted.count == 3 && fronted[2] !== window
              && !fronted[2].isVisible, "Reopening a copy that has no window yet makes one")
        check(launches == [true, false, false], "Only the window of a launch comes forward whatever is in front. A window that is called back asks")

        // Another copy that reaches the same settings folder through a symlink.
        let link = temp.appendingPathComponent("desk-link")
        try fm.createSymbolicLink(at: link, withDestinationURL: dir)
        let aliased = Store(link)
        check(aliased.dir.path != store.dir.path && WindowClaim.take(aliased) == nil && WindowClaim.key(aliased) == WindowClaim.key(store),
              "A copy that comes through a symlink is refused the window, and names the settings folder as the first copy does")
        let second = AppDelegate(forceWindow: true, state: state(aliased))
        second.front = { _, _ in fatalError("FAILED: A second copy must not put up a window") }
        // The first copy is this program here, which must not come to the front.
        var yielded: [pid_t] = []
        second.yield = { yielded.append($0.processIdentifier) }
        let shown = fronted.count, quits = app.quits
        second.application(app, open: [URL(fileURLWithPath: paths[3])])
        try await wait { fronted.count > shown && app.quits > quits }
        check(fronted.count == shown + 1 && fronted.last === window && app.quits == quits + 1 && desk.path == paths[3] && yielded == [getpid()],
              "It summons the first copy, hands it the folder it was asked to open, and quits")

        // Quitting while a change is still being saved.
        func pinned() -> Bool { (try? store.projects().contains { $0.path == paths[0] && $0.pinned }) == true }
        func hold() -> Int32 {
            let lock = open(store.file("state.lock").path, O_CREAT | O_RDWR, 0o600)
            precondition(lock >= 0 && flock(lock, LOCK_EX) == 0)
            return lock
        }
        func release(_ lock: Int32) { precondition(flock(lock, LOCK_UN) == 0 && close(lock) == 0) }
        desk.select(Project(path: paths[0]))
        check(delegate.applicationShouldTerminate(app) == .terminateNow && !desk.busy, "With nothing being saved, Quit does not wait")
        var lock = hold()
        desk.perform(.pin)
        let put = delegate.applicationShouldTerminate(app)
        try await Task.sleep(for: .milliseconds(100))
        check(put == .terminateLater && app.replies.isEmpty && desk.busy && !pinned(),
              "Quit with a save in flight is put off, and not answered while the save waits for the lock")
        release(lock)
        try await wait { !app.replies.isEmpty }
        check(app.replies == [true] && pinned() && !desk.busy, "Once the save has landed the quit goes on, with the change on disk")
        lock = hold()
        delegate.grace = .milliseconds(200)
        desk.perform(.pin)
        let clock = ContinuousClock(), began = clock.now
        let again = delegate.applicationShouldTerminate(app)
        try await wait { app.replies.count > 1 }
        check(again == .terminateLater && app.replies == [true, true] && clock.now - began < .seconds(1) && desk.busy && pinned(),
              "A lock that stays held cannot keep the app from quitting: the wait has an end")
        release(lock)
        await desk.settled()
        delegate.grace = .seconds(3)
        // A turn that the quit cut short has the picture after it still being taken.
        let picture = DispatchSemaphore(value: 0), said = app.replies.count
        UndoKeeper.shared.end(in: TurnUndo(folder: temp.path, place: temp.appendingPathComponent("no-copies"))) { _ in picture.wait() }
        let cut = delegate.applicationShouldTerminate(app)
        try await Task.sleep(for: .milliseconds(100))
        check(cut == .terminateLater && app.replies.count == said, "Quit waits for the picture after a turn it cut short")
        picture.signal()
        try await wait { app.replies.count > said }
        check(app.replies.last == true && !UndoKeeper.shared.isEnding, "And goes on once it is taken")

        // A finished launch and a closed window end the app from its own code. They wait for the same saves.
        func launched() { desk.quit() }
        lock = hold()
        desk.perform(.pin)
        let ends = app.quits, answers = app.replies.count
        launched()
        try await Task.sleep(for: .milliseconds(100))
        check(app.quits == ends && desk.busy && !pinned(), "A finished launch with a save in flight does not end the app yet")
        release(lock)
        try await wait { app.quits > ends }
        check(app.quits == ends + 1 && pinned() && app.replies.count == answers, "It ends once the change is on disk")
        // That quit comes from a task. Put off, it would wait for an answer that only the main thread it blocks could give.
        lock = hold()
        desk.perform(.pin)
        check(delegate.applicationShouldTerminate(app) == .terminateNow && desk.busy, "The quit that follows that wait is never put off again")
        release(lock)
        await desk.settled()
        // Asked for again during that wait, as when a session ends just then: the window is back and the app stays.
        lock = hold()
        desk.perform(.pin)
        launched()
        let back = fronted.count
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        release(lock)
        await desk.settled()
        try await Task.sleep(for: .milliseconds(150))
        check(fronted.count == back + 1 && fronted.last === window && app.quits == ends + 1 && !desk.busy,
              "A reopen during that wait keeps the app and brings its window back")
        delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        try await wait { app.quits > ends + 1 }
        check(app.quits == ends + 2, "Closing the window ends the app")
    }
}
