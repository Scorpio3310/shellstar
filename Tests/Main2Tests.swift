// The main checks, part 2: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    static func updates(_ temp: URL, catalog result: Catalog) async throws {
        check(HarnessVersion.read("2.1.346 (Claude Code)") == "2.1.346" && HarnessVersion.read("codex-cli 0.177.4") == "0.177.4"
              && HarnessVersion.read("OpenClaw 2026.12.10 (0f68edc)") == "2026.12.10"
              && HarnessVersion.read("Hermes Agent v1.0.3 (2026.9.24) · stable · local 0d1146454c1f") == "1.0.3"
              && HarnessVersion.read("GitHub Copilot CLI 1.0.125.") == "1.0.125" && HarnessVersion.read("vibe 3.2.3") == "3.2.3"
              && HarnessVersion.read("1.19.6") == "1.19.6" && HarnessVersion.read("2.1.347-beta.1") == "2.1.347",
              "The version is read from what each harness prints for --version")
        check(HarnessVersion.read("") == nil && HarnessVersion.read("command not found: claude") == nil && HarnessVersion.read("node18 abc1.2.3") == nil
              && HarnessVersion.read("1.2.3rc1") == nil && HarnessVersion.read("1.2.3.4.5") == nil && HarnessVersion.read("7") == nil
              && HarnessVersion.read(String(repeating: "x", count: 500) + " 1.2.3") == nil,
              "Text without a version, a number inside a word, and a number that is not a plain version are not one")
        check(HarnessVersion.newer("2.1.346", than: "2.1.332") && HarnessVersion.newer("2.2", than: "2.1.999") && HarnessVersion.newer("2026.12.10", than: "2026.9.24")
              && HarnessVersion.newer("1.0.0.1", than: "1.0") && !HarnessVersion.newer("2.1.346", than: "2.1.346") && !HarnessVersion.newer("2.1", than: "2.1.0")
              && !HarnessVersion.newer("2.1.9", than: "2.1.10") && !HarnessVersion.newer("latest", than: "1.0") && !HarnessVersion.newer("1.0.1", than: "beta")
              && !HarnessVersion.newer("1.0.1-rc", than: "1.0.0"),
              "Versions are compared number by number, and what is not a plain version is never the newer one")
        check(HarnessVersion.latest(in: Data(#"{"stable":"2.1.332","latest":"2.1.346","next":"2.1.346"}"#.utf8)) == "2.1.346"
              && HarnessVersion.latest(in: Data(#"{"latest":"1.0.126-4"}"#.utf8)) == nil && HarnessVersion.latest(in: Data(#"{"stable":"1.0.0"}"#.utf8)) == nil
              && HarnessVersion.latest(in: Data(#"{"latest":7}"#.utf8)) == nil && HarnessVersion.latest(in: Data("<html>".utf8)) == nil
              && HarnessVersion.latest(in: Data(#"["2.0.0"]"#.utf8)) == nil,
              "The registry's newest version is the one tagged latest, when that is a plain version")
        check(Harness.known.filter { !$0.package.isEmpty }.allSatisfy { HarnessVersion.package($0.package) } && HarnessVersion.package("opencode-ai")
              && !["", "@scope", "@/x", "a/b", "../x", "@a/b/c", "A", "a b", "@a/b?c", "a%2Fb", "-/x", ".hidden"].contains(where: HarnessVersion.package),
              "A package is asked for by a name npm could take, and by nothing that could lead elsewhere")
        let codes = Harness.named("opencode")
        check([nil, "1.19.6", "2.0.0", "2.6.6", "10.1", "next"].map { codes.package(for: $0) } == ["opencode-ai", "opencode-ai", "@opencode/cli", "@opencode/cli", "@opencode/cli", "opencode-ai"]
              && HarnessVersion.package("@opencode/cli") && Harness.known.filter { $0.id != "opencode" }.allSatisfy { $0.package(for: "2.6.6") == $0.package }
              && HarnessVersion.read("opencode v2.6.6") == "2.6.6",
              "OpenCode 2 is looked up where it is published, which is another package than version 1's")
        let table = Harness.known.map {
            [$0.id, $0.continues.joined(separator: " "), $0.resumes.joined(separator: " "), $0.update.joined(separator: " "), $0.package].joined(separator: "|")
        }
        check(table == ["claude|--continue|--resume|claude update|@anthropic-ai/claude-code",
                        "codex|resume --last|resume|codex update|@openai/codex",
                        "opencode|--continue||opencode upgrade|opencode-ai",
                        "openclaw|||openclaw update|openclaw",
                        "hermes|--continue||hermes update|",
                        "pi|--continue|--resume|pi update|@earendil-works/pi-coding-agent",
                        "vibe|--continue|--resume|vibe update|",
                        "copilot|--continue|--resume|copilot update|@github/copilot",
                        "qwen|--continue|--resume|qwen update|@qwen-code/qwen-code",
                        "omp|--continue|--resume|omp update|@oh-my-pi/pi-coding-agent",
                        "goose|||goose update|"]
              && Harness.known.allSatisfy { $0.update.first == $0.id } && Harness.named("newcomer").update.isEmpty,
              "What each harness is asked for is what its own help says: how it goes on, lists, and updates itself")

        check(HarnessRegistry.source([:]) == "https://registry.npmjs.org" && HarnessRegistry.source(["SHELLSTAR_HARNESS_REGISTRY": "http://127.0.0.1:8123"]) == "http://127.0.0.1:8123"
              && HarnessRegistry.source(["SHELLSTAR_HARNESS_REGISTRY": "http://localhost:9/"]) == "http://localhost:9"
              && ["off", "", "https://127.0.0.1:1", "http://example.com:80", "http://127.0.0.1", "http://127.0.0.1:80/x", "http://u@127.0.0.1:80",
                  "http://127.0.0.1:80?x=1", "http://127.0.0.1.example.com:80"].allSatisfy { HarnessRegistry.source(["SHELLSTAR_HARNESS_REGISTRY": $0]) == nil },
              "The registry is npm's. Only a stand-in on this Mac can be named in its place, and any other word there asks nowhere")
        check(HarnessRegistry.address(of: "@anthropic-ai/claude-code", at: "https://registry.npmjs.org")?.absoluteString
                == "https://registry.npmjs.org/-/package/@anthropic-ai/claude-code/dist-tags"
              && HarnessRegistry.address(of: "../etc", at: "https://registry.npmjs.org") == nil, "It is asked for a package's tags and for nothing else")
        let registry = try StubServer()
        let at = "http://127.0.0.1:\(registry.port)"
        registry.answers.withLock {
            $0 = ["GET /-/package/@anthropic-ai/claude-code/dist-tags": (200, #"{"stable":"2.1.332","latest":"2.1.346"}"#),
                  "GET /-/package/preview/dist-tags": (200, #"{"latest":"3.0.0-rc.1"}"#),
                  "GET /-/package/moved/dist-tags": (307, "{}"),
                  "GET /-/package/refused/dist-tags": (403, #"{"latest":"9.9.9"}"#),
                  "GET /-/package/large/dist-tags": (200, #"{"latest":"1.0.0","pad":""# + String(repeating: "x", count: HarnessRegistry.most) + "\"}")]
        }
        let said = [await HarnessRegistry.newest(of: "@anthropic-ai/claude-code", at: at), await HarnessRegistry.newest(of: "preview", at: at),
                    await HarnessRegistry.newest(of: "moved", at: at), await HarnessRegistry.newest(of: "refused", at: at),
                    await HarnessRegistry.newest(of: "large", at: at), await HarnessRegistry.newest(of: "absent", at: at),
                    await HarnessRegistry.newest(of: "../x", at: at), await HarnessRegistry.newest(of: "preview", at: nil)]
        check(said == ["2.1.346", nil, nil, nil, nil, nil, nil, nil], "Over HTTP: the latest version, and none from a preview, a redirect, a refusal, an answer too long or no answer")
        check(registry.asked.withLock { $0 } == ["@anthropic-ai/claude-code", "preview", "moved", "refused", "large", "absent"].map { "GET /-/package/\($0)/dist-tags" },
              "Each question names one package, carries no key, follows no redirect, and a name that is none is not sent")
        registry.stop()

        // A stand-in for a harness's own program. It knows which version it is and how to update, and keeps both in a file.
        let root = temp.appendingPathComponent("updates"), bin = root.appendingPathComponent("bin"), home = root.appendingPathComponent("home")
        let folder = root.appendingPathComponent("Project")
        for url in [bin, home, folder] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        try #"""
            #!/bin/sh
            state="$HOME/claude-version"
            [ -f "$state" ] || echo 2.1.332 > "$state"
            case "$1" in
              --version) echo "$(cat "$state") (Claude Code)" ;;
              update) echo "Checking for updates"; echo 2.1.346 > "$state"; echo "${SHELLSTAR_EMBEDDED:-unset}|$TERM_PROGRAM|$PWD" > "$HOME/update-ran"; echo "UPDATED to 2.1.346" ;;
              *) exit 64 ;;
            esac

            """#.write(to: bin.appendingPathComponent("claude"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\necho 'warning: something 9.9.9 is old' >&2\necho 'codex-cli 0.177.4'\n".write(to: bin.appendingPathComponent("codex"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\necho ready\nexit 3\n".write(to: bin.appendingPathComponent("hermes"), atomically: true, encoding: .utf8)
        for name in ["claude", "codex", "hermes"] { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent(name).path) }
        var setup = ChatSetup()
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": home.path, "PATH": bin.path + ":/usr/bin:/bin", "SHELLSTAR_EMBEDDED": "1", "TERM": "dumb", "TERM_PROGRAM": "Apple_Terminal"]
        let surroundings = ChatEnvironment.make(setup.environment, version: "1.0.0")
        func asking(_ program: String) -> [String] { [setup.shell.path] + setup.shell.arguments([program, "--version"]) }
        let read = [await Harness.version(asking("claude"), environment: surroundings), await Harness.version(asking("codex"), environment: surroundings),
                    await Harness.version(asking("hermes"), environment: surroundings), await Harness.version(asking("nosuchprogram"), environment: surroundings),
                    await Harness.version(["relative", "--version"], environment: surroundings)]
        check(read == ["2.1.332", "0.177.4", nil, nil, nil],
              "The program itself says its version, through the shell a chat starts in. What it complains about is not read, and a program that is not there says nothing")

        let launch = try ChatLaunch.update(Harness.named("claude"), path: folder.path, setup: setup)
        check(launch.executable == "/bin/sh" && launch.arguments == ["-c", "exec \"$@\"", "sh", "claude", "update"] && launch.directory == folder.path
              && launch.start == home.path && !launch.environment.contains { $0.hasPrefix("SHELLSTAR_EMBEDDED=") } && launch.environment.contains("TERM_PROGRAM=Shellstar"),
              "An update is the harness's own command in the shell a chat starts in, run in the home folder and listed under the project")
        func refused(_ harness: Harness, _ path: String = folder.path) -> LauncherError? {
            do { _ = try ChatLaunch.update(harness, path: path, setup: setup); return nil } catch { return error as? LauncherError }
        }
        var odd = Harness.named("claude")
        odd.update = ["/bin/rm", "-rf"]
        var blank = Harness.named("claude")
        blank.update = ["claude", ""]
        check(refused(Harness.named("newcomer")) == .invalid && refused(odd) == .invalid && refused(blank) == .invalid
              && refused(Harness.named("claude"), "relative") == .invalid && refused(Harness.named("claude"), root.appendingPathComponent("gone").path) == .missing,
              "A harness without an update command, a command that is a path or has an empty word, and a folder that is not there start nothing")
        let asChat: LauncherError?
        do { _ = try ChatLaunch.make(mode: .update, path: folder.path, model: large, setup: setup); asChat = nil } catch { asChat = error as? LauncherError }
        check(asChat != nil && Harness.known.allSatisfy { $0.arguments(.update) == nil } && ChatMode.update.label == "Update", "No chat starts in the mode of an update")

        let store = Store(root.appendingPathComponent("settings"))
        try store.record(folder.path, time: 100, limit: 10)
        try store.assign(folder.path, model: large)
        check(store.harnessUpdates && store.newestVersions().isEmpty, "Until it is switched off, the registry may be asked, and nothing is known yet")
        try store.note(newest: "2.1.340", of: "claude", at: 1_700_000_000)
        try store.note(newest: "0.177.4", of: "codex", at: 1_700_000_500)
        let kept = store.newestVersions()
        check(kept.count == 2 && kept["claude"]?.version == "2.1.340" && kept["claude"]?.asked == 1_700_000_000 && kept["codex"]?.version == "0.177.4"
              && (try? store.note(newest: "latest", of: "claude", at: 5)) == nil && (try? store.note(newest: "1.0.0", of: "Not A Name", at: 5)) == nil
              && (try? store.note(newest: "1.0.0", of: "claude", at: 0)) == nil && store.newestVersions().count == 2,
              "What the registry said is kept with its time, and nothing that is not a version of a harness is")
        try #"{"claude":"2.1.340 1700000000","codex":"junk","pi":"1.0.0 soon","Bad Name":"1.0.0 5","vibe":"1.0 -4"}"#
            .write(to: store.file(Store.versions), atomically: true, encoding: .utf8)
        check(store.newestVersions().keys.sorted() == ["claude"], "A kept line that is no version and time is passed over")

        // The window. It reads the version through its stand-in for the shell, and asks its stand-in for the registry.
        let versions = Shared<[String: String]>(["claude": "2.1.332", "codex": "0.177.4"]), latest = Shared<[String: String]>(["@anthropic-ai/claude-code": "2.1.346"])
        let questions = Shared<[String]>([]), readings = Shared<[[String]]>([])
        var services = inert
        services.version = { command, environment in
            readings.update { $0.append(Array(command.suffix(2)) + [environment["SHELLSTAR_EMBEDDED"] ?? "unset", environment["TERM_PROGRAM"] ?? ""]) }
            return versions.get()[command.dropLast().last ?? ""]
        }
        services.newest = { package in
            questions.update { $0.append(package) }
            return latest.get()[package]
        }
        let window = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] }, fetch: { _, _ in result },
                                 services: services, setup: setup)
        window.catalog = result
        window.reload()
        let day = Date(timeIntervalSince1970: 1_700_000_000 + 25 * 3600)
        check(window.selected?.path == folder.path && window.updateChecks && window.upgrade == nil && window.newestVersions == ["claude": "2.1.340"]
              && readings.get().isEmpty && questions.get().isEmpty && window.title(.updateHarness) == "Update Claude Code…",
              "A window that has not begun asks nothing by itself, and knows what the registry said the last time")
        // QA round 7: before oMLX said what is installed, every harness counted as installed, and one that was not
        // there was offered its update. Until its program says which version it is, none is offered.
        window.requestUpdate()
        check(!window.can(.updateHarness) && !window.updatable(window.harness) && window.updateRequest == nil,
              "A harness whose program has said no version is offered no update, and asking for one does nothing")
        await window.checkVersion(now: day)
        check(readings.get() == [["claude", "--version", "unset", "Shellstar"]] && questions.get() == ["@anthropic-ai/claude-code"]
              && window.can(.updateHarness) && window.updatable(window.harness)
              && window.installedVersions == ["claude": "2.1.332"] && window.newestVersions["claude"] == "2.1.346"
              && window.upgrade == Upgrade(harness: window.harness, installed: "2.1.332", newest: "2.1.346")
              && store.newestVersions()["claude"]?.version == "2.1.346" && store.newestVersions()["claude"]?.asked == Int(day.timeIntervalSince1970),
              "After a day the harness is asked for its version and the registry for the newest, and a newer one is offered and remembered")
        await window.checkVersion(now: day.addingTimeInterval(3 * 3600))
        check(readings.get().count == 1 && questions.get().count == 1, "Neither is asked again within hours")
        await window.checkVersion(now: day.addingTimeInterval(7 * 3600))
        check(readings.get().count == 2 && questions.get().count == 1, "The version is read again after six hours, the registry only after a day")
        latest.set([:])
        await window.checkVersion(now: day.addingTimeInterval(25 * 3600))
        await window.checkVersion(now: day.addingTimeInterval(25 * 3600 + 600))
        check(questions.get().count == 2 && readings.get().count == 3 && window.upgrade?.newest == "2.1.346", "A registry that does not answer is not asked again at once, and what it said before stands")
        await window.checkVersion(now: day.addingTimeInterval(25 * 3600 + 1900))
        check(questions.get().count == 3, "It is asked again half an hour later")

        window.setUpdateChecks(false)
        await window.settled()
        await window.checkVersion(now: day.addingTimeInterval(80 * 3600))
        check(!window.updateChecks && !store.harnessUpdates && window.upgrade == nil && questions.get().count == 3 && readings.get().count == 4
              && window.installedVersions["claude"] == "2.1.332",
              "With the checks switched off the registry is not asked and nothing is offered. The version is still read: it is shown in the menu")
        window.setUpdateChecks(true)
        await window.settled()
        check(window.updateChecks && store.harnessUpdates && window.upgrade?.newest == "2.1.346", "Switched on again, what is known is offered again")

        window.pickHarness("codex")
        await window.settled()
        latest.set(["@openai/codex": "0.177.4"])
        await window.checkVersion(now: day.addingTimeInterval(81 * 3600))
        check(window.tool == "codex" && window.installedVersions["codex"] == "0.177.4" && questions.get().last == "@openai/codex" && window.upgrade == nil
              && window.title(.updateHarness) == "Update Codex…", "A harness that is the newest is not offered an update, and can still be asked to look for one")
        window.pickHarness("hermes")
        await window.settled()
        let before = questions.get().count
        versions.update { $0["hermes"] = "1.0.3" }
        await window.checkVersion(now: day.addingTimeInterval(82 * 3600))
        check(window.installedVersions["hermes"] == "1.0.3" && questions.get().count == before && window.upgrade == nil && window.can(.updateHarness),
              "A harness that is not in the registry is asked for its version only, and keeps its update command")
        window.pickHarness("claude")
        await window.settled()

        // The run itself, in the window.
        let terminals = window.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        window.requestUpdate()
        check(window.updateRequest?.id == "claude" && terminals.chats.isEmpty, "Asked to update, the window asks first and runs nothing")
        window.cancelUpdate()
        window.confirmUpdate()
        check(window.updateRequest == nil && terminals.chats.isEmpty, "Cancel runs nothing, and there is nothing to confirm afterwards")
        window.perform(.updateHarness)
        window.confirmUpdate()
        guard let run = terminals.chats.first else { fatalError("FAILED: An update runs in the window") }
        check(terminals.chats.count == 1 && terminals.shown === run && run.mode == .update && run.tool == "claude" && run.folder == folder.path
              && run.subtitle == "Updating Claude Code" && window.status(of: run).isEmpty && !window.can(.updateHarness),
              "Confirmed, the update is listed under its project, says what it is, and shows no line of chat facts")
        let ended = await until { run.over }
        let wrote = (try? String(contentsOf: home.appendingPathComponent("update-ran"), encoding: .utf8)) ?? ""
        check(ended && run.phase == .ended(0) && screen(run).contains("UPDATED to 2.1.346") && run.outcome == "Claude Code update finished"
              && run.subtitle == "Claude Code update" && wrote == "unset|Shellstar|\(String(cString: realpath(home.path, nil)))\n",
              "The harness's own command ran in the home folder, in a chat's environment without the launcher's own word, and its end is said in plain words")
        versions.update { $0["claude"] = "2.1.346" }
        let surveyed = readings.get().count
        await window.settleUpdates()
        await window.settleUpdates()
        check(readings.get().count == surveyed + 1 && window.installedVersions["claude"] == "2.1.346" && window.upgrade == nil,
              "When the run has ended the version is read again, once, and the offer goes")
        window.requestClose(run)
        window.confirmClose()
        _ = await until { !terminals.busy }

        versions.update { $0["hermes"] = "1.0.3" }
        window.pickHarness("hermes")
        await window.settled()
        window.requestUpdate()
        window.confirmUpdate()
        guard let failing = terminals.chats.last, failing.mode == .update else { fatalError("FAILED: Another update runs") }
        let failed = await until { failing.over }
        check(failed && failing.phase == .ended(3) && failing.outcome == "The update ended with an error (code 3)", "An update that fails says so, with its code")
        window.requestClose(failing)
        window.confirmClose()
        var gone = Harness.named("vibe")
        gone.installed = true
        let missing = try ChatLaunch.update(gone, path: folder.path, setup: setup)
        let absent = terminals.open(missing, mode: .update, model: "", tool: "vibe")
        let unfound = await until { absent.over }
        check(unfound && absent.outcome == "The update could not be started (code 127)", "A program that is not there could not be started, and that is said")
        window.requestClose(absent)
        window.confirmClose()
        _ = await until { !terminals.busy }
        check(terminals.chats.isEmpty, "The update runs leave nothing behind")
    }

    // MARK: Launch options, chats from the last run, and worktrees

    static func additions(_ temp: URL, catalog result: Catalog) async throws {
        let root = temp.appendingPathComponent("additions")
        let throwaway = root.appendingPathComponent("home")
        try fm.createDirectory(at: throwaway, withIntermediateDirectories: true)

        // MARK: A line of launch options

        func split(_ text: String) -> [String]? { try? LaunchOptions.words(text, home: "/Users/me") }
        func fault(_ text: String, for tool: String = "claude") -> String? {
            do { _ = try LaunchOptions.read(text, for: tool); return nil } catch { return (error as? LaunchOptions.Fault)?.text ?? "?" }
        }
        check(split("--permission-mode plan") == ["--permission-mode", "plan"] && split("  a   b  ") == ["a", "b"] && split("") == []
              && split(#"-p "fix the tests" 'it''s' a\ b "q\"x\\y" ''"#) == ["-p", "fix the tests", "its", "a b", "q\"x\\y", ""],
              "A line of options is split into words by blanks, with quotes and backslashes as a shell reads them")
        check(split(#"--add-dir ~/notes ~ '~/kept' x~/y "~" \~/z"#) == ["--add-dir", "/Users/me/notes", "/Users/me", "~/kept", "x~/y", "~", "~/z"]
              && split("$HOME `id` *.txt $(date) a;b |c") == ["$HOME", "`id`", "*.txt", "$(date)", "a;b", "|c"],
              "A leading ~ that is not quoted is the home folder, and nothing else is filled in, matched or run")
        check(fault("'open") == "A quote is opened and not closed." && fault("ends\\") != nil && fault("a\u{7}b") != nil
              && fault(String(repeating: "x", count: LaunchOptions.longest + 1)) != nil
              && fault(Array(repeating: "w", count: LaunchOptions.most + 1).joined(separator: " ")) != nil
              && fault(Array(repeating: "w", count: LaunchOptions.most).joined(separator: " ")) == nil,
              "A quote left open, a backslash at the end, a character that cannot be shown and a line too long are said, not guessed at")
        let mixed = try LaunchOptions.read("--cross-session --permission-mode plan --opus big --haiku=small -- --model x --cross-session", for: "claude")
        check(mixed.launcher == ["--cross-session", "--opus", "big", "--haiku", "small"]
              && mixed.harness == ["--permission-mode", "plan", "--model", "x", "--cross-session"],
              "With Claude Code, oMLX's own options go to oMLX and every other word to Claude Code. After a -- of one's own, all of them do")
        let codex = try LaunchOptions.read("--cross-session --tools-profile x --opus big", for: "codex")
        let claw = try LaunchOptions.read("--tools-profile minimal --cross-session", for: "openclaw")
        check(codex.launcher.isEmpty && codex.harness == ["--cross-session", "--tools-profile", "x", "--opus", "big"]
              && claw.launcher == ["--tools-profile", "minimal"] && claw.harness == ["--cross-session"],
              "An option oMLX has for one harness is just a word for another")
        check(fault("--model x") == "--model cannot be set here. The model is chosen on the project's page." && fault("--model=x") != nil
              && fault("--api-key secret", for: "codex")?.hasPrefix("--api-key cannot be set here.") == true && fault("-- --model x") == nil
              && fault("--cross-session=1") == "--cross-session takes no value." && fault("--opus") == "--opus needs a value after it."
              && fault("--opus --sonnet") != nil && fault("--sonnet=") != nil
              && fault("--tools-profile wide", for: "openclaw") == "--tools-profile is one of minimal, coding, messaging and full."
              && fault("--tools-profile=full", for: "openclaw") == nil,
              "The model and oMLX's key are not set here, and an option of oMLX's that lacks its value or has a wrong one is refused with the reason")
        check(mixed.command(tool: "claude", model: "m", words: ["--continue"])
                == ["launch", "claude", "--model", "m", "--cross-session", "--opus", "big", "--haiku", "small", "--", "--continue",
                    "--permission-mode", "plan", "--model", "x", "--cross-session"]
              && LaunchOptions().command(tool: "pi", model: "m") == ["launch", "pi", "--model", "m"]
              && LaunchOptions(launcher: ["--cross-session"]).command(tool: "claude", model: "m") == ["launch", "claude", "--model", "m", "--cross-session"]
              && LaunchOptions().command(tool: "codex", model: "m", words: ["resume", "--last"]) == ["launch", "codex", "--model", "m", "--", "resume", "--last"],
              "oMLX's options stand before the --, the launcher's own words for going on right after it, then the project's")
        check(mixed.advice?.contains("telemetry and feature-flag requests to Anthropic") == true && mixed.advice?.contains("tier model") == true
              && claw.advice == nil && codex.advice == nil && LaunchOptions(harness: ["--cross-session", "--opus"]).advice == nil
              && LaunchOptions(launcher: ["--sonnet", "x"]).advice == "A tier model set here is not counted in the context window the project shows.",
              "What an option of oMLX's changes beyond its words is said: traffic to Anthropic, and tier models the window does not count")
        check(LaunchOptionsSheet.note(Harness.named("claude")) == "Every word goes to Claude Code as it is, except oMLX's own --cross-session, --haiku, --opus and --sonnet."
              && LaunchOptionsSheet.note(Harness.named("openclaw")) == "Every word goes to OpenClaw as it is, except oMLX's own --tools-profile."
              && LaunchOptionsSheet.note(Harness.named("codex")) == "Every word goes to Codex as it is."
              && LaunchOptionsSheet.whole("own --cross-session, --haiku") == "own -\u{2060}-\u{2060}cross-\u{2060}session, -\u{2060}-\u{2060}haiku"
              && LaunchOptionsSheet.whole("plain words") == "plain words",
              "The sheet names oMLX's own options for the harness, and keeps each name whole where the sentence wraps")
        check(["plain-1.0/x", "two words", "it's", "", "a=b"].map(LaunchOptions.quoted) == ["plain-1.0/x", "'two words'", "'it'\\''s'", "''", "a=b"]
              && LaunchOptions.tidy("  --a\n--b\t c  ") == "--a --b  c" && LaunchOptions.plain("x") && !LaunchOptions.plain("")
              && !LaunchOptions.plain("a\u{1B}b"), "A command line is shown as it could be typed, and a kept line is one line")

        // MARK: Kept per folder and harness, and told to the Terminal menu

        let store = Store(root.appendingPathComponent("settings"))
        func project(_ name: String, plan: String = #"echo "RAN:$2:$6"; IFS= read -r line; exit 0"#) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try plan.write(to: url.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
            return url
        }
        let one = try project("one"), two = try project("two")
        for (index, item) in [two, one].enumerated() {
            try store.record(item.path, time: 100 + index, limit: 10)
            try store.assign(item.path, model: large)
        }
        check(store.launchOptions().isEmpty, "A project has no options until someone gives it some")
        try store.assign(one.path, options: "--cross-session --permission-mode plan -p 'two words' ''", harness: "claude")
        try store.assign(one.path, options: "--full-auto", harness: "codex")
        try store.assign(two.path, options: "'never closed", harness: "claude")
        check(store.launchOptions() == ["claude:" + one.path: "--cross-session --permission-mode plan -p 'two words' ''", "codex:" + one.path: "--full-auto",
                                        "claude:" + two.path: "'never closed"]
              && (try? store.assign("relative", options: "x", harness: "claude")) == nil && (try? store.assign(one.path, options: "x", harness: "Not A Name")) == nil
              && (try? store.assign(one.path, options: "a\nb", harness: "claude")) == nil && (try? store.assign(one.path, options: "", harness: "claude")) == nil
              && store.launchOptions().count == 3,
              "Options are kept as typed, for one harness in one folder, and nothing that is not a line for a harness in a folder is kept")
        let told = TerminalApp.snapshot(result, store).filter { $0.hasPrefix("opt\t") }
        check(told == ["opt\t\(one.path)\tclaude\to\t--cross-session", "opt\t\(one.path)\tclaude\th\t--permission-mode", "opt\t\(one.path)\tclaude\th\tplan",
                       "opt\t\(one.path)\tclaude\th\t-p", "opt\t\(one.path)\tclaude\th\ttwo words", "opt\t\(one.path)\tclaude\th\t",
                       "opt\t\(one.path)\tcodex\th\t--full-auto"],
              "The Terminal menu is told each word and where it goes, in order, and nothing of a line that cannot be read")
        try store.assign(two.path, options: nil, harness: "claude")
        try store.assign(one.path, options: nil, harness: "codex")
        try store.assign(one.path, options: nil, harness: "claude")
        check(store.launchOptions().isEmpty, "Taken away, they are gone from the file")

        // MARK: The sheet

        let script = root.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": throwaway.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let running = Shared<String?>(nil), made = Shared<[WorktreePlan]>([]), answer = Shared<String?>(nil), gate = Shared<Bool>(true)
        var services = inert
        services.identify = { _, _, _ in running.get() }
        services.repository = { $0.hasSuffix("/shop") || $0.contains("/shop-worktrees/") ? Repository(branch: "main") : nil }
        services.worktree = { plan in
            made.update { $0.append(plan) }
            while !gate.get() { try? await Task.sleep(for: .milliseconds(10)) }
            if let said = answer.get() { return said }
            try? fm.createDirectory(atPath: plan.project, withIntermediateDirectories: true)
            try? #"echo "RAN:$2:$6"; IFS= read -r line; exit 0"#.write(toFile: plan.project + "/plan", atomically: true, encoding: .utf8)
            return nil
        }
        func window() -> PickerState {
            let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in sample }, fetch: { _, _ in result },
                                    services: services, setup: setup)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            state.catalog = result
            state.reload()
            return state
        }
        func pressed(_ code: UInt16, _ text: String) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                             characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        }
        let first = window()
        check(first.selected?.path == one.path && first.optionsText.isEmpty && first.can(.launchOptions) && first.extras.isEmpty,
              "A project starts as oMLX starts it, and its options can be asked for")
        first.perform(.launchOptions)
        check(first.screen == .options && first.optionsDraft.isEmpty && first.optionsFault == nil
              && first.optionsPreview == "omlx launch claude --model \(large)", "The sheet opens with what the project has, and shows the command line that leads to")
        first.optionsDraft = "--cross-session --permission-mode plan -p 'two words'"
        check(first.optionsAdvice?.hasPrefix("--cross-session lets other Claude Code sessions reach this one.") == true, "and what that line lets out of the Mac")
        check(first.optionsFault == nil && first.optionsPreview == "omlx launch claude --model \(large) --cross-session -- --permission-mode plan -p 'two words'"
              && !first.key(pressed(36, "\r"), focus: .text) && !first.key(pressed(125, "\u{F701}")) && first.terminals.chats.isEmpty && first.screen == .options,
              "What is typed is read at once, and Return and the arrows are the sheet's own: no chat starts behind it")
        first.optionsDraft = "--model other"
        first.saveOptions()
        await first.settled()
        check(first.optionsFault?.hasPrefix("--model cannot be set here.") == true && first.optionsPreview == nil && first.screen == .options
              && store.launchOptions().isEmpty, "A line that cannot be taken is not saved, and the sheet stays to say why")
        first.optionsDraft = "  --cross-session --permission-mode plan\n"
        first.saveOptions()
        await first.settled()
        check(first.screen == .projects && first.optionsText == "--cross-session --permission-mode plan"
              && store.launchOptions() == ["claude:" + one.path: "--cross-session --permission-mode plan"],
              "Saved, the line is the project's for its harness, tidied to one line, and the sheet closes")
        first.pickHarness("codex")
        await first.settled()
        check(first.optionsText.isEmpty, "Another harness for the project has options of its own, and none yet")
        first.pickHarness("claude")
        await first.settled()
        first.select(Project(path: two.path))
        check(first.optionsText.isEmpty, "And another project has none of this one's")
        first.select(Project(path: one.path))
        first.show(.options)
        check(first.optionsDraft == "--cross-session --permission-mode plan", "Opened again, the sheet has the line to change")
        check(first.key(pressed(53, "\u{1B}")) && first.screen == .projects && first.optionsText == "--cross-session --permission-mode plan",
              "Escape closes the sheet and keeps what was saved")
        first.show(.options)
        first.optionsDraft = ""
        first.saveOptions()
        await first.settled()
        check(first.optionsText.isEmpty && store.launchOptions().isEmpty && first.screen == .projects, "An empty line takes the options away")

        // MARK: The chats that were open

        check(KeptChat.named(sample[0].id) && KeptChat.named("ses_4f8a9c_b") && !KeptChat.named("") && !KeptChat.named("--help")
              && !KeptChat.named("a b") && !KeptChat.named("a/b") && !KeptChat.named(String(repeating: "a", count: 101)),
              "A conversation's name is one that can be handed to a harness: letters, digits, hyphens and underscores")
        check(store.restoresChats && store.openChats().isEmpty, "Chats are offered again unless that is switched off, and none is kept yet")
        let many = (0 ..< Store.mostChats + 5).map { KeptChat(folder: one.path, harness: "claude", model: large, session: $0 == 0 ? sample[0].id : nil) }
        try store.keep(chats: many)
        check(store.openChats() == Array(many.prefix(Store.mostChats))
              && (try? store.keep(chats: [KeptChat(folder: "relative", harness: "claude", model: large)])) == nil
              && (try? store.keep(chats: [KeptChat(folder: one.path, harness: "claude", model: large, session: "--resume")])) == nil
              && (try? store.keep(chats: [KeptChat(folder: one.path, harness: "Not A Name", model: large)])) == nil
              && store.openChats().count == Store.mostChats, "Open chats are kept in order, up to a limit, and nothing the launcher could not have written is")
        try #"[{"folder":"relative","harness":"claude","model":"m"},{"folder":"\#(one.path)","harness":"claude","model":"-x"},"#
            .appending(#"{"folder":"\#(one.path)","harness":"claude","model":"m","session":"a b"},{"folder":"\#(two.path)","harness":"pi","model":""}]"#)
            .write(to: store.file(Store.chats), atomically: true, encoding: .utf8)
        check(store.openChats() == [KeptChat(folder: two.path, harness: "pi", model: "")], "An entry that is not sound is passed over")
        try "not json".write(to: store.file(Store.chats), atomically: true, encoding: .utf8)
        check(store.openChats().isEmpty, "A file that cannot be read counts as no chats")
        try store.keep(chats: [])
        check(!fm.fileExists(atPath: store.file(Store.chats).path), "With no chat open there is no file")

        first.restoreChats()
        check(await until { first.chatsRestored } && first.terminals.chats.isEmpty, "A start after which nothing was open lists nothing")
        first.launch("new")
        await first.settled()
        guard let chat = first.terminals.chats.first else { fatalError("FAILED: A chat opens in the window") }
        check(await until { screen(chat).contains("RAN:new:") } && chat.session == nil && !chat.dormant, "A new chat runs, and which conversation it is is not known yet")
        await first.remember()
        await first.settled()
        check(store.openChats() == [KeptChat(folder: one.path, harness: "claude", model: large)], "An open chat is noted in the settings folder as soon as it runs")
        running.set(sample[0].id)
        for _ in 0 ..< 5 { await first.remember() }
        await first.settled()
        check(chat.session == sample[0].id && store.openChats() == [KeptChat(folder: one.path, harness: "claude", model: large, session: sample[0].id)]
              && first.resumes(chat), "Once its harness says which conversation it is, that is noted with it")
        // The conversation changes inside the same process, as after /clear, and the app quits before the next look.
        running.set(sample[1].id)
        first.freeze()
        first.terminals.endAll()
        _ = await until { !first.terminals.busy }
        await first.remember()
        await first.settled()
        check(first.terminals.chats.isEmpty && store.openChats() == [KeptChat(folder: one.path, harness: "claude", model: large, session: sample[1].id)],
              "Quitting notes each chat once more as it is at that moment, and the chats that end with the app stay noted")
        first.thaw()
        check(first.terminals.chats.count == 1 && first.terminals.chats[0].dormant && first.terminals.shown == nil,
              "An app that stays after all lists the chats it ended on its way out")
        first.terminals.endAll()

        let second = window()
        second.restoreChats()
        check(await until { second.terminals.chats.first?.title == sample[1].title }, "At the next start the chat is listed again, under the title its harness keeps for it")
        guard let kept = second.terminals.chats.first else { fatalError("FAILED: A kept chat is listed") }
        check(second.terminals.chats.count == 1 && kept.dormant && kept.over && kept.phase == .ended(nil) && kept.subtitle == sample[1].title
              && kept.outcome == "Open when Shellstar last quit" && kept.status == "Not running" && kept.session == sample[1].id && kept.tool == "claude"
              && kept.model == large && second.terminals.shown == nil && second.terminals.quitQuestion == nil && second.resumes(kept)
              && screen(kept).contains("This chat was open when Shellstar last quit") && kept.process == nil,
              "It is a row with nothing running in it: not shown, not asked about when quitting, and it says what it is")
        await second.remember()
        await second.settled()
        check(store.openChats().count == 1, "A chat from last time that nobody has touched is offered at the start after that as well")
        running.set(nil)
        second.resume(in: kept)
        await second.settled()
        check(second.terminals.chats.count == 1 && second.terminals.chats[0] === kept && !kept.dormant && kept.mode == .resume && kept.session == sample[1].id,
              "Continue starts it in the same row")
        let resumed = await until { screen(kept).contains("RAN:resume:" + sample[1].id) }
        let handed = (try? Data(contentsOf: one.appendingPathComponent("args"))).map { String(decoding: $0, as: UTF8.self).split(separator: "\0").map(String.init) }
        check(resumed && handed == ["--native", "resume", one.path, large, "claude", sample[1].id],
              "and what goes on is the very conversation that was open, not the folder's newest")
        second.requestClose(kept)
        second.confirmClose()
        _ = await until { !second.terminals.busy }
        await second.remember()
        await second.settled()
        check(store.openChats().isEmpty && !fm.fileExists(atPath: store.file(Store.chats).path), "A chat that someone closes is not offered again")

        second.launch("new")
        await second.settled()
        await second.remember()
        await second.settled()
        check(store.openChats().count == 1 && second.restoresChats, "Another chat is noted in its turn")
        second.setRestoresChats(false)
        await second.settled()
        await second.remember()
        await second.settled()
        check(!second.restoresChats && !store.restoresChats && store.openChats().isEmpty && !fm.fileExists(atPath: store.file(Store.chats).path),
              "Switched off, nothing is noted and what was noted is gone")
        second.setRestoresChats(true)
        await second.settled()
        await second.remember()
        await second.settled()
        check(store.restoresChats && store.openChats().count == 1, "Switched on again, what is open now is noted")
        second.terminals.endAll()
        _ = await until { !second.terminals.busy }

        let gone = root.appendingPathComponent("gone").path
        try store.keep(chats: [KeptChat(folder: gone, harness: "claude", model: large, session: sample[0].id),
                               KeptChat(folder: two.path, harness: "claude", model: large),
                               KeptChat(folder: two.path, harness: "codex", model: large, session: sample[2].id)])
        let third = window()
        third.restoreChats()
        check(await until { third.chatsRestored } && third.terminals.chats.map(\.folder) == [two.path, two.path],
              "A kept chat whose folder is gone is not listed")
        let plain = third.terminals.chats[0], other = third.terminals.chats[1]
        check(plain.subtitle == "Claude Code chat" && !third.resumes(plain) && other.tool == "codex" && third.resumes(other) && third.goesOn(plain),
              "Without a known conversation it is only a chat from last time. One of another harness than the project has now goes on in its own")
        third.resume(in: plain)
        await third.settled()
        check(await until { screen(plain).contains("RAN:continue:") } && plain.mode == .continue && !plain.dormant,
              "Continue then goes on with the folder's newest conversation")
        third.terminals.endAll()
        _ = await until { !third.terminals.busy }
        try store.keep(chats: [])

        // MARK: A worktree of its own

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        check(Git.suggestion(Date(timeIntervalSince1970: 1_797_239_700), calendar: calendar) == "chat-1214-0915",
              "A new branch is offered a name from the day and the minute")
        check(["fix-login", "feature/login", "v1.2", "čiščenje", "a_b"].allSatisfy(Git.names)
              && !["", "-x", "a b", "a..b", "a~b", "a^b", "a:b", "a?b", "a*b", "a[b", "a\\b", "/a", "a/", "a//b", ".a", "a/.b", "a.lock", "a.lock/b", "a.", "@",
                   "a@{b", "HEAD", "a\tb", String(repeating: "a", count: 101)].contains(where: Git.names),
              "A branch's name is checked by git's own rules before git is asked")
        check(Git.slug("feature/login") == "feature-login" && Git.slug("fix: a  b") == "fix-a-b" && Git.slug("čiščenje") == "čiščenje"
              && Git.slug("///") == "" && Git.slug(".hidden.") == "hidden" && Git.slug("v1.2_x") == "v1.2_x",
              "The branch's name becomes part of the folder's, with what a folder should not have turned into hyphens")
        func write(_ text: String, _ path: String) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func planned(_ path: String, _ branch: String) -> (plan: WorktreePlan?, fault: String) {
            do { return (try Git.plan(for: root.appendingPathComponent(path).path, branch: branch), "") }
            catch { return (nil, (error as? WorktreePlan.Fault)?.text ?? "?") }
        }
        let shop = try project("shop")
        try write("ref: refs/heads/main\n", "shop/.git/HEAD")
        try write("abc\n", "shop/.git/refs/heads/main")
        try write("# pack-refs with: peeled fully-peeled sorted\n0123 refs/heads/packed/one\n4567 refs/tags/v1\n", "shop/.git/packed-refs")
        try fm.createDirectory(at: shop.appendingPathComponent("packages/app"), withIntermediateDirectories: true)
        let base = root.path + "/shop-worktrees/"
        check(planned("shop", "fix-login").plan == WorktreePlan(source: shop.path, folder: base + "shop-fix-login", project: base + "shop-fix-login", branch: "fix-login")
              && planned("shop", "  feature/login ").plan?.folder == base + "shop-feature-login" && planned("shop", "feature/login").plan?.branch == "feature/login",
              "A worktree goes beside the repository, in a folder named after the project and the branch")
        check(planned("shop/packages/app", "x").plan == WorktreePlan(source: shop.path + "/packages/app", folder: base + "shop-x",
                                                                    project: base + "shop-x/packages/app", branch: "x"),
              "A project that is a folder inside its repository is the same folder inside the worktree")
        check(planned("shop", "").fault == "Give the new branch a name." && planned("shop", "a b").fault == "git does not take this as a branch name."
              && planned("shop", "main").fault == "A branch named main is there already." && planned("shop", "packed/one").fault == "A branch named packed/one is there already."
              && planned("shop", "v1").plan != nil && planned("one", "x").fault == "This folder is not in a git repository.",
              "A name git would not take, a branch that is there already and a folder outside a repository are said before anything is made")
        try write("ref: refs/heads/topic\n", "shop/.git/worktrees/tree/HEAD")
        try write("../..\n", "shop/.git/worktrees/tree/commondir")
        try write("abc\n", "shop/.git/refs/heads/topic")
        try write("gitdir: \(shop.path)/.git/worktrees/tree\n", "shop-worktrees/shop-topic/.git")
        try fm.createDirectory(at: root.appendingPathComponent("shop-worktrees/shop-left"), withIntermediateDirectories: true)
        check(planned("shop-worktrees/shop-topic", "next").plan?.folder == base + "shop-next"
              && planned("shop-worktrees/shop-topic", "main").fault == "A branch named main is there already."
              && planned("shop", "topic").fault == "A branch named topic is there already."
              && planned("shop", "left").fault == "\(shortened(base + "shop-left")) is there already.",
              "A project that is a worktree itself gets its sibling beside it, not a nest of its own, and a folder that is there is not written over")
        try write("ref: refs/heads/main\n", "fresh/.git/HEAD")
        try fm.createDirectory(at: root.appendingPathComponent("fresh/.git/refs/heads"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("fresh/.git/objects"), withIntermediateDirectories: true)
        check(planned("fresh", "x").fault == "This repository has no commit yet, and a worktree starts from one." && planned("fresh", "").fault == planned("fresh", "x").fault,
              "A repository that has no commit yet says so, whatever the branch would be called")
        try store.record(shop.path, time: 300, limit: 10)
        try store.assign(shop.path, model: large)
        try store.assign(shop.path, harness: "claude")
        try store.assign(shop.path, options: "--permission-mode plan", harness: "claude")
        let fourth = window()
        fourth.select(Project(path: one.path))
        await fourth.settled()
        check(!fourth.can(.worktreeChat) && fourth.repository == nil, "A project outside a repository is offered no worktree")
        fourth.select(Project(path: shop.path))
        await fourth.settled()
        check(fourth.repository == Repository(branch: "main") && fourth.can(.worktreeChat), "One in a repository is")
        fourth.perform(.worktreeChat)
        check(fourth.place.isNew && fourth.screen == .projects && fourth.branchToCome?.hasPrefix("chat-") == true && fourth.drafts.focus == shop.path
              && !fourth.worktreeBusy && made.get().isEmpty, "New Chat in a New Worktree is the project's page with one to be made, and nothing is made yet")
        fourth.show(.worktree)
        check(fourth.worktreeDraft == fourth.branchToCome && fourth.worktreePlan?.folder == base + "shop-" + fourth.worktreeDraft && fourth.worktreeProblem.isEmpty,
              "The sheet has the branch's name and says where the worktree goes")
        fourth.worktreeDraft = "a b"
        fourth.nameWorktree()
        check(fourth.worktreePlan == nil && fourth.worktreeProblem == "git does not take this as a branch name." && fourth.screen == .worktree,
              "A name that cannot be used is not taken")
        fourth.worktreeDraft = "fix-login"
        fourth.nameWorktree()
        check(fourth.screen == .projects && fourth.branchToCome == "fix-login" && made.get().isEmpty, "One that can holds for the worktree to come")
        fourth.settleDraft()
        answer.set("git: fatal: nope")
        gate.set(false)
        fourth.begin(fourth.draft!)
        check(fourth.worktreeBusy && !fourth.can(.worktreeChat), "While git works no second worktree is asked for")
        fourth.begin(fourth.draft!)
        gate.set(true)
        check(await until { !fourth.worktreeBusy } && made.get().count == 1 && fourth.worktreeFault == "git: fatal: nope"
              && fourth.terminals.chats.isEmpty && fourth.path == shop.path, "What git says when it fails is said on the page, and nothing starts")
        answer.set(nil)
        fourth.begin(fourth.draft!)
        check(await until { fourth.terminals.chats.count == 1 } && fourth.worktreeFault.isEmpty, "When git has made the worktree, a chat opens")
        await fourth.settled()
        let tree = base + "shop-fix-login"
        guard let branched = fourth.terminals.chats.first else { fatalError("FAILED: A chat starts in the worktree") }
        check(made.get().last == WorktreePlan(source: shop.path, folder: tree, project: tree, branch: "fix-login") && branched.folder == tree
              && fourth.path == tree && fourth.screen == .projects && fourth.projects.first?.path == tree
              && store.assignments()[tree] == large && store.harnesses()[tree] == "claude"
              && store.launchOptions()["claude:" + tree] == "--permission-mode plan" && fourth.optionsText == "--permission-mode plan",
              "It runs in the new folder, which is a project of its own from then on with the model, harness and options of the one it came from")
        check(await until { screen(branched).contains("RAN:new:") }, "and it is a new chat")
        // Someone moves on while git is still at work.
        fourth.select(Project(path: shop.path))
        await fourth.settled()
        fourth.perform(.worktreeChat)
        fourth.show(.worktree)
        fourth.worktreeDraft = "later"
        fourth.nameWorktree()
        fourth.settleDraft()
        gate.set(false)
        fourth.begin(fourth.draft!)
        fourth.select(Project(path: one.path))
        gate.set(true)
        check(await until { !fourth.worktreeBusy && fourth.notice == "The worktree shop-later is ready." } && fourth.terminals.chats.count == 1
              && fourth.projects.contains { $0.path == base + "shop-later" } && fourth.path == one.path,
              "A worktree that is ready after its page was left joins the list, and no chat starts behind anyone's back")
        fourth.terminals.endAll()
        _ = await until { !fourth.terminals.busy }

        guard let real = Git.tool() else { return }
        // The real thing, with a git that knows none of the owner's settings.
        let quiet = ["HOME": throwaway.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                     "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid", "GIT_COMMITTER_NAME": "Test",
                     "GIT_COMMITTER_EMAIL": "test@example.invalid"]
        func git(_ folder: URL, _ arguments: String...) -> Bool {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: real)
            task.arguments = ["-C", folder.path, "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=trunk"] + arguments
            task.environment = quiet
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { return false }
            task.waitUntilExit()
            return task.terminationStatus == 0
        }
        let depot = root.appendingPathComponent("depot")
        try fm.createDirectory(at: depot.appendingPathComponent("docs"), withIntermediateDirectories: true)
        for name in ["a.txt", "docs/c.txt"] { try "x".write(to: depot.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        guard git(depot, "init", "-q"), git(depot, "add", "."), git(depot, "commit", "-q", "-m", "one") else { fatalError("FAILED: git depot") }
        try "changed".write(to: depot.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let shell = ChatShell(path: "/bin/sh", flags: [])
        let asked = try Git.plan(for: depot.appendingPathComponent("docs").path, branch: "side/quest")
        let said = await Git.addWorktree(asked, tool: real, shell: shell, environment: quiet)
        let side = root.path + "/depot-worktrees/depot-side-quest"
        check(said == nil && asked.folder == side && asked.project == side + "/docs" && Git.repository(asked.project) == Repository(branch: "side/quest")
              && (try? String(contentsOfFile: side + "/a.txt", encoding: .utf8)) == "x" && fm.fileExists(atPath: side + "/docs/c.txt")
              && (try? String(contentsOf: depot.appendingPathComponent("a.txt"), encoding: .utf8)) == "changed" && Git.repository(depot.path) == Repository(branch: "trunk"),
              "git makes the branch and checks the last commit out in the new folder. The project stays on its branch with its uncommitted change")
        let sibling = try? Git.plan(for: asked.project, branch: "next")
        check(sibling?.folder == root.path + "/depot-worktrees/depot-next" && sibling?.project == root.path + "/depot-worktrees/depot-next/docs"
              && (try? Git.plan(for: depot.path, branch: "side/quest")) == nil,
              "From the real worktree the next one goes beside it, and the branch that was just made is known to be there")
        // The worktrees and the branches as the project's page has them, and a branch that the folder changes to.
        let there = await Git.trees(depot.appendingPathComponent("docs").path), real1 = SidebarWorktree.realPath(side)
        check(there.map(\.branch) == ["side/quest"] && there.first?.path == real1 + "/docs", "The project's folder in each of the repository's other worktrees: \(there)")
        let back = await Git.trees(asked.project), outside = await Git.trees(root.path)
        check(back.map(\.branch) == ["trunk"] && outside.isEmpty, "and from a worktree the repository's own folder")
        guard git(depot, "branch", "topic"), git(depot, "branch", "other") else { fatalError("FAILED: git branch") }
        let free = await Git.branches(depot.path)
        check(Set(free) == ["topic", "other"], "The branches it can change to are not its own and not one that a worktree has: \(free)")
        let work = GitWork(tool: real, shell: shell, environment: quiet)
        check(await Git.change(depot.path, to: "topic", work: work) == nil && Git.repository(depot.path)?.branch == "topic"
              && (try? String(contentsOf: depot.appendingPathComponent("a.txt"), encoding: .utf8)) == "changed", "The folder changes its branch, and what is not committed goes along")
        guard git(depot, "commit", "-q", "-am", "two") else { fatalError("FAILED: git commit") }
        try "mine".write(to: depot.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let lost = await Git.change(depot.path, to: "trunk", work: work)
        check(lost == "Changes that are not committed are in the way of trunk. Commit them first." && Git.repository(depot.path)?.branch == "topic"
              && (try? String(contentsOf: depot.appendingPathComponent("a.txt"), encoding: .utf8)) == "mine", "and stays where a change would be lost: \(lost ?? "-")")
        let taken = await Git.change(depot.path, to: "side/quest", work: work), none = await Git.change(depot.path, to: "nowhere", work: work)
        check(taken?.hasPrefix("git: fatal:") == true && none?.hasPrefix("git: fatal:") == true && Git.repository(depot.path)?.branch == "topic", "A branch that a worktree has, or that is not there, is refused in git's words: \(taken ?? "-") \(none ?? "-")")
        guard git(depot, "checkout", "-q", "-f", "trunk") else { fatalError("FAILED: git checkout") }
        try "changed".write(to: depot.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        // Programs that a repository names for git to run. Nobody has said yet that the folder is to be trusted.
        let hooks = depot.appendingPathComponent(".git/hooks"), ran = root.appendingPathComponent("hook-ran")
        try fm.createDirectory(at: hooks, withIntermediateDirectories: true)
        let hook = hooks.appendingPathComponent("post-checkout"), watcher = depot.appendingPathComponent(".git/watcher")
        for file in [hook, watcher] {
            try "#!/bin/sh\necho \"$0\" >> '\(ran.path)'\n".write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        guard git(depot, "config", "core.fsmonitor", watcher.path),
              git(depot, "worktree", "add", "-q", "-b", "plain", root.path + "/depot-worktrees/plain"), fm.fileExists(atPath: ran.path) else {
            fatalError("FAILED: git runs the repository's post-checkout hook when it is asked plainly")
        }
        try fm.removeItem(at: ran)
        let calm = await Git.addWorktree(try Git.plan(for: depot.path, branch: "calm"), tool: real, shell: shell, environment: quiet)
        check(calm == nil && fm.fileExists(atPath: root.path + "/depot-worktrees/depot-calm/a.txt") && !fm.fileExists(atPath: ran.path),
              "A new worktree runs none of the repository's hooks, nor its file watcher: \((try? String(contentsOf: ran, encoding: .utf8)) ?? "none")")
        guard git(depot, "config", "--unset", "core.fsmonitor") else { fatalError("FAILED: git config") }
        try fm.removeItem(at: hook)
        let twice = await Git.addWorktree(WorktreePlan(source: depot.path, folder: root.path + "/depot-worktrees/depot-again", project: "", branch: "trunk"),
                                          tool: real, shell: shell, environment: quiet)
        check(twice?.hasPrefix("git: fatal:") == true && !fm.fileExists(atPath: root.path + "/depot-worktrees/depot-again"),
              "What git refuses is said in git's words, and nothing is left behind")
        let refused = [await Git.addWorktree(asked, tool: real, shell: shell, environment: quiet),
                       await Git.addWorktree(WorktreePlan(source: depot.path, folder: "relative", project: "", branch: "x"), tool: real, shell: shell, environment: quiet),
                       await Git.addWorktree(WorktreePlan(source: depot.path, folder: root.path + "/depot-worktrees/y", project: "", branch: "-x"), tool: real, shell: shell, environment: quiet)]
        let without = await Git.addWorktree(asked, tool: nil, shell: shell, environment: quiet)
        check(refused.allSatisfy { $0 == LauncherError.invalid.rawValue } && without == "git was not found on this Mac.",
              "A folder that is there already, a path that is not whole and a name that reads as an option never reach git, and a Mac without git says so")
    }
}
