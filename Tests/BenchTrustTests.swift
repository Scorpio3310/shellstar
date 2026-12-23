import AppKit
import Foundation
import Synchronization

// What a result of the Harness Benchmark may be trusted for: a run is not blamed for what the Mac, the engine or the
// account's own shell did, time asleep is no run's, runs of two versions are not mixed unasked, and every suite that
// comes with the app can be chosen. No real harness runs here, and no engine.
extension Tests {
    static func benchTrust(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("bench-trust")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        benchNoisyStart()
        try await benchClocks(root)
        try await benchStubborn(root)
        try await benchEveryTaskReachable(root)
        try await benchOnThisMac(root)
        try await benchEngineGone(root)
        try await benchTwoVersions(root)
        try benchUnread(root)
    }

    // MARK: What a run is blamed for

    private static func benchNoisyStart() {
        func trace(_ change: (inout BenchTrace) -> Void = { _ in }) -> BenchTrace {
            var value = BenchTrace(harness: "pi")
            value.events = 10
            value.finished = true
            value.reported.calls = 4
            change(&value)
            return value
        }
        let good = BenchVerdict(passed: true, tests: 3, total: 3), bad = BenchVerdict(passed: false, tests: 1, total: 3, problem: "1 of 3 tests passed.")
        // What an account's own start-up files print of programs that are gone, before the harness starts.
        let noise = "/Users/a/.zshrc:12: command not found: nvm\n(eval):1: connection refused\nzsh: no such file or directory: /opt/old/bin/tool\n"
        func judged(_ trace: BenchTrace, _ verdict: BenchVerdict, status: Int32 = 0, errors: String = noise, requests: [BenchProxy.Record]? = nil) -> (BenchOutcome, String?) {
            BenchRunner.outcome(trace: trace, ending: .init(status: status), verdict: verdict, errors: errors, requests: requests,
                                launcher: "/usr/local/bin/omlx-cli", harness: "pi")
        }
        check(judged(trace(), good).0 == .passed && judged(trace(), bad) == (.failed, "1 of 3 tests passed.")
              && judged(trace { $0.failed = true; $0.error = "boom" }, bad, status: 1) == (.crashed, "boom"),
              "What an account's start-up files print, as of a program that is gone, does not decide a run that worked, failed or crashed")
        let silent = trace { $0.events = 0; $0.finished = false; $0.reported.calls = nil }
        check(judged(silent, bad, status: 1, errors: noise + "zsh: command not found: pi\n") == (.unstarted, "zsh: command not found: pi")
              && judged(silent, bad, status: 1, errors: noise + "zsh: command not found: omlx-cli\n") == (.infra, "zsh: command not found: omlx-cli")
              && judged(silent, bad, status: 71, errors: "sandbox-exec: execvp() of 'pi' failed: No such file or directory\n").0 == .unstarted
              && judged(silent, bad, status: 1, errors: noise + "sandbox-exec: invalid profile\n").0 == .infra
              && judged(trace(), bad, status: 0, errors: "sandbox-exec: sandbox_apply: Operation not permitted\n").0 == .failed,
              "A harness, a launcher and a sandbox that did not start are still told apart, by the line that names them")
        check(judged(trace { $0.failed = true; $0.errorStatus = 507; $0.error = "507" }, good).0 == .passed && judged(trace { $0.failed = true; $0.errorStatus = 507; $0.error = "507" }, bad).0 == .memory,
              "A run the engine once refused for memory, which solved the task all the same, is solved")
    }

    // MARK: Time asleep, and heat

    private static func benchClocks(_ root: URL) async throws {
        var before = timespec(), after = timespec()
        clock_gettime(CLOCK_UPTIME_RAW, &before)
        let now = BenchRunner.seconds(BenchClock.awake.now())
        clock_gettime(CLOCK_UPTIME_RAW, &after)
        func seconds(_ time: timespec) -> Double { Double(time.tv_sec) + Double(time.tv_nsec) / 1e9 }
        check(now >= seconds(before) - 0.001 && now <= seconds(after) + 0.001, "A run is measured by the Mac's time awake")

        // A clock that stands still, as the Mac's does while it sleeps: more time passes than the limit, and none of it counts.
        let still = BenchClock { .seconds(100) }
        let process = try BenchProcess.spawn(["/bin/sleep", "0.8"], environment: ["PATH": "/usr/bin:/bin"], directory: root.path, output: null(), errors: null())
        let ended = await BenchProcess.wait(process, limit: .milliseconds(200), clock: still)
        let late = try BenchProcess.spawn(["/bin/sleep", "30"], environment: ["PATH": "/usr/bin:/bin"], directory: root.path, output: null(), errors: null())
        let over = await BenchProcess.wait(late, limit: .milliseconds(200))
        check(ended.status == 0 && !ended.timedOut && over.timedOut, "Time the Mac slept does not use up a run's limit, and time awake does")

        let peaks = BenchPeaks()
        for state in ["fair", "serious", "nominal"] { peaks.thermal(state) }
        check(peaks.thermal == "serious", "The worst heat of a run is the one that is kept")
    }

    /// A server that an agent left behind in a session of its own, and that takes no notice of a polite end.
    private static func benchStubborn(_ root: URL) async throws {
        let file = root.appendingPathComponent("stubborn.pid")
        let perl = #"exit 0 if fork; POSIX::setsid(); exit 0 if fork; $SIG{TERM} = $SIG{HUP} = $SIG{INT} = "IGNORE"; open(my $f, ">", $ARGV[0]) or die; print $f $$; close $f; exec "/bin/sleep", "305""#
        let process = try BenchProcess.spawn(["/bin/sh", "-c", "/usr/bin/perl -MPOSIX -e '" + perl + "' \"$1\"; sleep 0.5", "sh", file.path],
                                             environment: ["PATH": "/usr/bin:/bin"], directory: root.path, output: null(), errors: null())
        let ended = await BenchProcess.wait(process, limit: .seconds(30))
        let left = (try? String(contentsOf: file, encoding: .utf8)).flatMap { pid_t($0) }
        try await Task.sleep(for: .milliseconds(200))
        let runs = left.flatMap(ProcessTree.entry).map { !$0.zombie } ?? false
        if runs, let left { kill(left, SIGKILL) }
        check(ended.status == 0 && left != nil && !runs, "What a run left behind ends with it, also when it ignores being asked to")
    }
    private static func null() -> Int32 { open("/dev/null", O_WRONLY | O_CLOEXEC) }

    // MARK: Every suite can be chosen

    private static func benchEveryTaskReachable(_ root: URL) async throws {
        var services = inert
        services.harnesses = { _, _ in Harness.parse("  claude  Claude Code (installed)\n  opencode  OpenCode (not installed)\n  pi  Pi (installed)") }
        let picker = PickerState(store: Store(root.appendingPathComponent("suites-store")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in Catalog(state: .offline) }, services: services)
        picker.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        await picker.survey()
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites")
        let shipped = BenchSuite.available(in: folder)
        let archive = BenchArchive(folder: root.appendingPathComponent("suites-results"))
        let coordinator = BenchCoordinator(runner: BenchRunner(engine: inertEngine), archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": "/usr/local/bin/node"]) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: shipped, state: picker)
        await model.look()
        model.model = large
        model.chosen = ["pi"]
        var reached: [String: Set<String>] = [:]
        for choice in model.choices { if let suite = model.suite(choice) { reached[suite.id, default: []].formUnion(suite.tasks.map(\.id)) } }
        let all = Dictionary(uniqueKeysWithValues: shipped.map { ($0.id, Set($0.tasks.map(\.id))) })
        let folders = try fm.contentsOfDirectory(atPath: folder.path).filter { fm.fileExists(atPath: folder.appendingPathComponent($0 + "/suite.json").path) }
        // The suite of before is there for the results made with it, and no choice.
        let offered = all.filter { $0.key != BenchResult.Suite.classic }
        check(reached == offered && all.count == folders.count && all.count >= 3,
              "Every suite that comes with the app, and every task of it, can be chosen in the window, but for the one of before"
              + (reached == offered ? "" : ": \(reached.mapValues(\.count)), and there are \(offered.mapValues(\.count))"))
        let choices = model.choices.map(model.name)
        check(choices == ["Quick", "Standard", "Full", "Hard"] && Set(choices).count == model.choices.count && model.suiteChoice == .quick,
              "The choices have names of their own, Hard after the tiers, and Quick is still the one chosen first")
        model.suiteChoice = .hard
        check(model.suite?.id == "hard" && model.suite?.tasks.count == 6 && model.detail(.hard).hasPrefix("6 tasks · about 1 h ") && model.detail(.hard).hasSuffix(" · Preview")
              && model.preview.contains("meant to be harder") && model.preview.contains("not yet measured") && !model.preview.contains("Work suite") && model.title(.hard) == "Hard (6 tasks)",
              "Hard says how many tasks it has, how long they take, what they are for, and that it is a preview: \(model.detail(.hard))")
        var hard = benchShippedSample(shipped.first { $0.id == "core" }!, model: large)
        hard.suite = .init(id: "hard", version: 1, title: "Hard", tasks: shipped.first { $0.id == "hard" }!.tasks.map(\.id))
        model.suiteChoice = .quick
        model.runAgain(hard)
        check(model.suiteChoice == .hard && hard.suite.label == "Hard", "A result of Hard runs again as Hard")
        model.lid = true
        let lidded = model.summary
        model.lid = false
        check(lidded.contains("If it sleeps with its lid closed, the benchmark waits until it wakes") && !model.summary.contains("lid"),
              "A Mac with a lid is told what closing it does to a benchmark, and one without is not")
    }

    // MARK: Only this Mac's models

    private static func benchOnThisMac(_ root: URL) async throws {
        var services = inert
        services.harnesses = { _, _ in Harness.parse("  pi  Pi (installed)") }
        let picker = PickerState(store: Store(root.appendingPathComponent("cloud-store")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in Catalog(state: .offline) }, services: services)
        picker.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        await picker.survey()
        var cloud = picker.catalog.models.first { $0.id == large }!
        cloud.id = "gpt-oss:120b-cloud"
        cloud.remote = "ollama.com"
        let own = picker.catalog.models
        picker.catalog.models = [cloud] + own
        let shipped = BenchSuite.available(in: URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites"))
        let archive = BenchArchive(folder: root.appendingPathComponent("cloud-results"))
        let coordinator = BenchCoordinator(runner: BenchRunner(engine: inertEngine), archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": "/usr/local/bin/node"]) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: shipped, state: picker)
        await model.look()
        model.chosen = ["pi"]
        model.model = cloud.id
        model.include(cloud.id, true)
        check(own.contains { $0.id == large } && model.models.map(\.id) == own.map(\.id).filter { !$0.isEmpty } && model.chosenModel?.cloud == false
              && !model.lineup.contains(where: \.cloud) && model.plan?.lineup.contains { $0.id == cloud.id } == false,
              "A cloud model, which the engine only passes requests on to, is not offered, and not run on when it was chosen before")

        // A result an older version made on one: shown, and it does not go on there.
        let core = shipped.first { $0.id == "core" }!
        var finished = benchShippedSample(core, model: large)
        finished.state = .finished
        var paused = finished
        paused.state = .paused
        paused.runs.removeLast(2)
        let goes = model.repeatable(finished) && model.resumable(paused)
        finished.setup.model = cloud.id
        paused.setup.model = cloud.id
        check(goes && !model.repeatable(finished) && !model.closable(finished) && !model.resumable(paused), "A result made on a cloud model does not go on")
        model.runAgain(finished)
        check(model.chosenModel?.cloud == false, "and runs again on a model of this Mac's")

        picker.catalog.models = [cloud]
        check(model.blocker.contains("has only cloud models") && model.plan == nil, "With cloud models only, the window says why there is nothing to start: \(model.blocker)")
        picker.catalog.models = []
        check(model.blocker.contains("lists no model"), "and without any, that the engine lists none")
    }

    // MARK: Stand-ins for a coordinator

    /// An engine and a harness's launcher for the coordinator, which can go away, come back, and change their versions.
    final class BenchStage: Sendable {
        struct State {
            /// The run at whose start the engine goes away, counted from 1. Nil for one that stays.
            var leaves: Int?
            /// How often the engine is asked for before it is back. Nil for one that stays away.
            var returns: Int?
            var gone = false
            /// "refused": the harness can't reach the engine. "cut": it was at work when the engine went away.
            /// "setup": it does not start although the engine is there.
            var how = "refused"
            var runs = 0
            var log: [String] = []
            var versions = ["pi": "1.0.0", "opencode": "7.0.0"]
            var engine = "0.9.1"
        }
        let state = Mutex(State())
        /// The engine's port, and the one outside that the sandbox must not reach.
        let server: StubServer, outside: StubServer
        init() throws { (server, outside) = (try StubServer(), try StubServer()) }
        var log: [String] { state.withLock { let log = $0.log; $0.log = []; return log } }
    }

    private static func benchStage(_ root: URL, _ name: String) throws -> (BenchStage, BenchCoordinator, BenchPlan) {
        let base = root.appendingPathComponent(name)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let stage = try BenchStage()
        var suite = try BenchSuite.load(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites/core"))
        suite.tasks = ["py-paginate", "sh-pipeline"].map { id in suite.tasks.first { $0.id == id }! }
        // Beside the runs' folder: the sandbox hides what is in it from a run.
        let stub = root.appendingPathComponent("stub-\(name).sh")
        try """
            #!/bin/sh
            tool=$1; how=$2
            task=$(basename "$(dirname "$(dirname "$PWD")")")
            case "$how" in
            refused) echo "oMLX server is not running at http://127.0.0.1:1"; exit 1 ;;
            cut) head -n 3 "$STUB_FIXTURES/$tool-task.jsonl"; echo "stream closed" >&2; exit 1 ;;
            setup) echo "sandbox-exec: no room for the profile" >&2; exit 1 ;;
            esac
            case "$*" in *"Reply with OK."*) cat "$STUB_FIXTURES/$tool-ok.jsonl"; exit 0 ;; esac
            cat "$STUB_FIXTURES/$tool-task.jsonl"; cp -R "$STUB_SUITE/$task/solution/." .
            """.write(to: stub, atomically: true, encoding: .utf8)
        let engine = BenchEngine(
            name: "Stub", port: stage.server.port,
            launch: { tool, _ in
                stage.state.withLock { state in
                    state.runs += 1
                    if state.runs == state.leaves { state.gone = state.how != "setup" }
                    let broken = state.gone || state.how == "setup" && state.runs >= state.leaves ?? .max
                    state.log.append(tool)
                    return ["/bin/sh", stub.path, tool, broken ? state.how : "up", "--"]
                }
            },
            reference: { _, model in model },
            catalog: { _ in
                stage.state.withLock { state in
                    if state.gone, let left = state.returns {
                        state.returns = left - 1
                        if left <= 1 { state.gone = false; state.leaves = nil }
                    }
                    return Catalog(state: state.gone ? .offline : .empty)
                }
            },
            load: { _ in stage.state.withLock { $0.log.append("load"); return $0.gone ? .failed("nothing answers") : .done } },
            unload: { _ in .done }, busy: { 0 }, memory: { nil }, usage: { _ in BenchUsage(requests: 1) },
            version: { stage.state.withLock { $0.engine } })
        var runner = BenchRunner(engine: engine, shell: ChatShell(path: "/bin/zsh", flags: []), root: base,
                                 hidden: suite.tasks.map(\.hidden), keeping: .week, settle: .milliseconds(200))
        // No harness of this Mac is asked for its options.
        runner.options = { _, _, _ in [] }
        runner.environment = env.merging(["STUB_FIXTURES": fm.currentDirectoryPath + "/Tests/BenchFixtures", "STUB_SUITE": try benchAnswers(suite, in: root).path]) { $1 }
        let coordinator = BenchCoordinator(runner: runner, archive: BenchArchive(folder: base.appendingPathComponent("results")))
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": nil]) }
        coordinator.versions = { id in stage.state.withLock { $0.versions[id] } }
        coordinator.outside = ("127.0.0.1", stage.outside.port)
        coordinator.idleStep = .milliseconds(30)
        coordinator.enginePatience = .milliseconds(300)
        let plan = BenchPlan(suite: suite, harnesses: [BenchHarness.named("pi")!, BenchHarness.named("opencode")!], model: "m", window: 32768)
        return (stage, coordinator, plan)
    }
    private static func told(_ result: BenchResult?) -> String { "\(result.map { "\($0.state) \($0.problem ?? "") \($0.runs.map { "\($0.id) \($0.outcome) \($0.error ?? "")" })" } ?? "no result")" }

    // MARK: An engine that goes away

    private static func benchEngineGone(_ root: URL) async throws {
        // Two warm-ups, then the first run is made; the engine is gone from the second on.
        let (stage, coordinator, plan) = try benchStage(root, "gone")
        stage.state.withLock { $0.leaves = 4 }
        coordinator.start(plan)
        await coordinator.settle()
        let paused = coordinator.result!
        check(paused.state == .paused && paused.runs.map(\.outcome) == [.passed, .infra] && coordinator.phase == .paused && !coordinator.holdingAwake
              && paused.problem == "Stub stopped answering. Start it, then choose Resume to go on.",
              "When the engine goes away the benchmark pauses and says so, and does not use up the runs that are left: \(told(paused)) after \(stage.state.withLock(\.log))")
        stage.state.withLock { $0.gone = false; $0.leaves = nil }
        coordinator.resume(paused, plan: BenchPlan.resuming(paused, suites: [plan.suite])!)
        await coordinator.settle()
        let done = coordinator.result!
        check(done.state == .finished && done.counted.count == 4 && done.counted.allSatisfy { $0.outcome == .passed } && done.problem == nil,
              "Resumed when the engine is back, it makes the run that was lost and the rest: \(told(done))")

        // Gone while a harness was at work, and back soon after: the engine's failure, not the harness's.
        let (brief, second, short) = try benchStage(root, "back")
        brief.state.withLock { $0.leaves = 4; $0.how = "cut"; $0.returns = 3 }
        second.start(short)
        await second.settle()
        let whole = second.result!
        check(whole.state == .finished && whole.runs.map(\.outcome) == [.passed, .infra, .passed, .passed, .passed]
              && whole.runs[1].error?.hasPrefix("Stub stopped answering during the run.") == true
              && brief.log == ["load", "pi", "opencode", "pi", "opencode", "load", "opencode", "opencode", "pi"],
              "An engine that comes back by itself, as after an update, is waited for, loads the model again, and the run it cut off is made again: \(told(whole))")

        // The engine answers, and nothing starts: after two runs in a row it is not the tasks.
        let (broken, third, last) = try benchStage(root, "setup")
        broken.state.withLock { $0.leaves = 3; $0.how = "setup" }
        third.start(last)
        await third.settle()
        let halted = third.result!
        check(halted.state == .paused && halted.runs.map(\.outcome) == [.infra, .infra, .infra, .infra]
              && halted.problem?.hasPrefix("Two runs in a row could not start: sandbox-exec: no room for the profile. When that is right again, ") == true,
              "Two runs in a row that can't start pause the benchmark, with what is wrong: \(told(halted))")
        broken.state.withLock { $0.how = "refused"; $0.leaves = nil }
        third.resume(halted, plan: BenchPlan.resuming(halted, suites: [last.suite])!)
        await third.settle()
        check(third.result?.state == .finished && third.result?.counted.count == 4,
              "and Resume makes those runs, however often they could not start before: \(told(third.result))")
    }

    // MARK: Two versions in one result

    private static func benchTwoVersions(_ root: URL) async throws {
        let (stage, coordinator, plan) = try benchStage(root, "versions")
        coordinator.start(plan)
        await coordinator.settle()
        let first = coordinator.result!
        _ = stage.log
        check(first.state == .finished && first.runs.allSatisfy { $0.version == (first.version(of: $0)) && $0.version != nil && $0.engineVersion == "0.9.1" }
              && !BenchAdvisor.advise(first).contains { $0.kind == .mixed }, "Each run keeps the harness's version and the engine's: \(told(first))")
        let every = BenchPlan.everyTask(first, suites: [plan.suite])!
        let kept = coordinator.archive.load(first.id)

        // Pi and the engine were updated since.
        stage.state.withLock { $0.versions["pi"] = "2.0.0"; $0.engine = "0.9.2" }
        coordinator.resume(first, plan: every)
        await coordinator.settle()
        let asked = coordinator.changed
        check(asked?.versions == [.init(harness: "pi", name: "Pi", then: "1.0.0", now: "2.0.0"), .init(harness: nil, name: "Stub", then: "0.9.1", now: "0.9.2")]
              && asked?.engine == nil && coordinator.phase == .idle && stage.log == [] && kept != nil && coordinator.archive.load(first.id) == kept
              && asked?.text.hasPrefix("Pi is now 2.0.0, and was 1.0.0 in this result and Stub is now 0.9.2, and was 0.9.1 in this result. ") == true,
              "Runs of another version are not added unasked: nothing ran, the result is as it was, and the question names both: \(asked?.text ?? "not asked")")
        coordinator.resume(first, plan: every, mixing: true)
        await coordinator.settle()
        let both = coordinator.result!
        check(coordinator.changed == nil && both.state == .finished && both.runs.count == 8 && stage.log.prefix(2) == ["load", "pi"]
              && both.versions(of: "pi").map(\.version) == ["1.0.0", "2.0.0"] && both.versions(of: "pi").map(\.runs) == [2, 2]
              && both.versions(of: "opencode").map(\.version) == ["7.0.0"] && both.engineVersions.map(\.runs) == [4, 4]
              && stage.state.withLock { $0.runs } == 2 + 4 + 1 + 4,
              "Told to, it goes on, warms up only the harness that changed, and marks the runs with their version: \(told(both))")
        let advice = BenchAdvisor.advise(both).filter { $0.kind == .mixed }
        check(advice.map(\.line) == ["Pi changed between the runs: 1.0.0 (2 runs) and 2.0.0 (2 runs).", "Stub changed between the runs: 0.9.1 (4 runs) and 0.9.2 (4 runs)."]
              && BenchAdvisor.lead(BenchAdvisor.advise(both)).contains { $0.kind == .mixed },
              "The result says that its figures are of both versions, among what it says first: \(advice.map(\.text))")
        let csv = BenchExport.csv(both), lines = csv.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let column = lines[0].split(separator: ",").firstIndex(of: "harness_version") ?? 0
        check(lines[0].hasSuffix("harness_version,engine_version") && Set(lines[1 ... 8].map { $0.split(separator: ",", omittingEmptySubsequences: false)[column] }) == ["1.0.0", "2.0.0", "7.0.0"]
              && BenchExport.markdown(both).contains("Pi 1.0.0 and 2.0.0") && BenchExport.markdown(both).contains("Stub (0.9.1 and 0.9.2)")
              && BenchRunDetail.who(both.runs.last { $0.harness == "pi" }!, in: both).contains("Pi 2.0.0")
              && !BenchRunDetail.who(both.runs.last { $0.harness == "opencode" }!, in: both).contains("7.0.0"),
              "The exports and a run's own view say which version it was")

        // The same versions as last time, one that can't be read, and one of a harness with nothing left to run.
        coordinator.resume(both, plan: BenchPlan.everyTask(both, suites: [plan.suite])!)
        await coordinator.settle()
        check(coordinator.changed == nil && coordinator.result?.runs.count == 12, "The versions of the last runs are the ones compared: nothing is asked twice")
        check(BenchCoordinator.versions(since: first, harnesses: [:], engine: nil).isEmpty, "A version that can't be read now says nothing")

        // Another engine: that can't be one result.
        var other = first
        other.setup.engine = "Ollama"
        coordinator.resume(other, plan: every)
        await coordinator.settle()
        check(coordinator.changed?.engine == "Stub" && coordinator.changed?.title == "This result ran on Ollama" && coordinator.result?.id == first.id
              && coordinator.result?.runs.count == 12,
              "A result of another engine does not go on on this one")
        // A result from before runs kept their versions has the ones it began with.
        var old = first
        for index in old.runs.indices { old.runs[index].version = nil; old.runs[index].engineVersion = nil }
        let written = try BenchArchive.encoder.encode(old), read = try? BenchArchive.decoder.decode(BenchResult.self, from: written)
        check(old.versions(of: "pi").map(\.version) == ["1.0.0"] && BenchCoordinator.versions(since: old, harnesses: ["pi": "2.0.0"], engine: "0.9.1").map(\.name) == ["Pi"]
              && read?.runs.count == 4 && read?.runs.allSatisfy { $0.version == nil && $0.engineVersion == nil } == true && read?.versions(of: "pi").map(\.version) == ["1.0.0"],
              "A result from before the runs kept their versions is read, and compared by the versions it began with")
    }

    // MARK: Results that can't be read

    private static func benchUnread(_ root: URL) throws {
        let archive = BenchArchive(folder: root.appendingPathComponent("unread"))
        try archive.save(benchSample())
        let picker = PickerState(store: Store(root.appendingPathComponent("unread-store")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let model = BenchWindowModel(coordinator: BenchCoordinator(runner: BenchRunner(engine: inertEngine), archive: archive), archive: archive, suites: [], state: picker)
        let before = model.unread
        try Data(#"{"schema": 99}"#.utf8).write(to: archive.folder.appendingPathComponent("2027-01-01T00-00-00Z-aaaa.json"))
        model.reload()
        check(before == 0 && model.unread == 1 && model.history.count == 1, "A result that can't be read is counted, not passed over in silence")
    }
}
