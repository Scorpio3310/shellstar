import AppKit
import Darwin
import Foundation

// Tests/BrowserHarness/run.sh, in a virtual machine: one real harness with the browser, in every situation. The window's own
// state starts it as the app does, through the finished app's launcher script and helper, against Tests/BrowserHarness/canned.js,
// a model that opens, reads, fills, clicks and takes pictures. A line for each situation, `LIVE <harness> <view> <row> ok|NO <detail>`.

extension Tests {
    static func browserLive() async throws {
        let live = try BrowserLive(ProcessInfo.processInfo.environment)
        // Nothing that hangs keeps the machine: what was found by then is printed already.
        Task.detached { [limit = live.limit] in
            try? await Task.sleep(for: limit)
            print("LIVE \(ProcessInfo.processInfo.environment["SHELLSTAR_LIVE_HARNESS"] ?? "?") - time NO not done after \(limit)")
            fflush(stdout)
            await live.close()
            exit(3)
        }
        await live.run()
        await live.close()
        print("LIVE \(live.harness) done, \(live.failed) of \(live.count) not ok")
        exit(live.failed == 0 ? 0 : 1)
    }
}

@MainActor final class BrowserLive {
    let harness: String, limit: Duration
    private let project: String, app: URL, log: URL, port: Int, only: Set<String>, views: [String]
    private let state: PickerState, engine: any Engine
    private(set) var failed = 0, count = 0
    private var windows: [NSWindow] = []
    private let clock = ContinuousClock(), began = ContinuousClock.now

    init(_ given: [String: String]) throws {
        func need(_ name: String) throws -> String {
            guard let value = given["SHELLSTAR_LIVE_" + name], !value.isEmpty else { print("LIVE: SHELLSTAR_LIVE_\(name) is needed"); exit(2) }
            return value
        }
        harness = try need("HARNESS")
        project = try need("PROJECT")
        app = URL(fileURLWithPath: try need("APP"))
        log = URL(fileURLWithPath: try need("LOG"))
        port = Int(try need("PORT")) ?? 0
        limit = .seconds(Int(given["SHELLSTAR_LIVE_LIMIT"] ?? "") ?? 170)
        only = Set((given["SHELLSTAR_LIVE_ONLY"] ?? "").split(separator: ",").map(String.init))
        views = (given["SHELLSTAR_LIVE_VIEWS"] ?? "chat,terminal").split(separator: ",").map(String.init)
        var setup = ChatSetup()
        let script = app.appendingPathComponent("Contents/Resources/Shellstar.command").path
        setup.script = { script }
        // As an app opened from the Finder has it: not this run's own variables.
        setup.environment = given.filter { !$0.key.hasPrefix("SHELLSTAR_LIVE_") && !["SHELLSTAR_TEST_ONLY", "SHELLSTAR_HELPER", "CFFIXED_USER_HOME"].contains($0.key) }
        let store = Store()
        state = PickerState(store: store, setup: setup)
        engine = Engines.make(["hermes", "openclaw"].contains(harness) ? .omlx : .endpoint, store: store)
        startBrowser()
        // Each chat with a proxy of the app's, as the app has it at first.
        if given["SHELLSTAR_LIVE_WATCH"] == "true" { watch = NetworkWatch.start(hub: state.network) }
    }
    private var watch: NetworkWatch?
    private func startBrowser() {
        state.browsers.start(store: state.store, helper: app.appendingPathComponent("Contents/Helpers/shellstar-browser").path,
                             resources: app.appendingPathComponent("Contents/Resources").path, chats: { [state] in state.terminals.chats })
    }
    func close() async { await state.terminals.closeAll(); state.browsers.stop(); watch?.stop() }

    // MARK: What it says

    private func say(_ view: String, _ row: String, _ fine: Bool, _ detail: String = "") {
        count += 1
        if !fine { failed += 1 }
        print("LIVE \(harness) \(view) \(row) \(fine ? "ok" : "NO") \(Self.short(detail)) [\((clock.now - began).formatted(.units(allowed: [.seconds], width: .narrow)))]")
        fflush(stdout)
    }
    private static func short(_ text: String, _ limit: Int = 420) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? line.prefix(limit) + "…" : line
    }
    private func wants(_ row: String) -> Bool { only.isEmpty || only.contains(row) }

    // MARK: The canned model's side

    private struct Fact: @unchecked Sendable { let all: [String: Any]
        var step: Int { all["step"] as? Int ?? 0 }
        var knows: String { all["knows"] as? String ?? "-" }
        var browser: [String] { all["browser"] as? [String] ?? [] }
        var last: String { all["last"] as? String ?? "" }
        var image: Bool { all["image"] as? Bool ?? false }
        var words: String { all["words"] as? String ?? "" }
        var sub: Bool { all["sub"] as? Bool ?? false }
        var missing: String? { all["missing"] as? String }
        var number: Int { all["k"] as? Int ?? 0 }
        /// A request of the script's, not a title's or a summary's.
        var mine: Bool { !script.isEmpty }
        var script: String { (all["script"] as? String ?? "").trimmingCharacters(in: .whitespaces) }
    }
    /// `of`: only what was asked with these steps, and what subagents asked: another chat may be at work at the same time.
    private func facts(after mark: Int = 0, of steps: [String]? = nil) -> [Fact] {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]).map(Fact.init) }
            .filter { $0.number > mark && (steps == nil || $0.sub || !$0.mine || $0.script == steps?.joined(separator: " | ").prefix(120).trimmingCharacters(in: .whitespaces)) }
    }
    private var mark: Int { facts().last?.number ?? 0 }
    private func page(_ name: String) -> String { "http://127.0.0.1:\(port + 1)/\(name)" }

    /// One prompt, from the person's message to the end of the harness's turn.
    private struct Turn: Sendable {
        var facts: [Fact] = []
        var asked: [String] = []
        var rows: [String] = []
        var ended = false
        var stop = ""
        var steps: [BrowserStep] = []
        var main: [Fact] { facts.filter { $0.mine && !$0.sub } }
        var first: Fact? { main.first { ($0.all["tools"] as? Int ?? 0) > 0 } ?? main.first }
        /// What the harness's last tool call gave the model.
        var last: String { main.last?.last ?? "" }
        var done: Bool { main.contains { $0.words.hasPrefix("Done, ") } }
        var said: String { main.last.map { $0.words.isEmpty ? "step \($0.step)" : $0.words } ?? "the model was not asked" }
        var did: String { steps.map { ($0.ok ? "" : "✗ ") + $0.summary }.joined(separator: "; ") }
    }

    // MARK: A chat in the Chat view

    private func begin(blocked: Bool = false) async -> OpenChat? {
        let chat = state.openInChat(in: project, model: "demo-model", tool: harness, engine: engine, switches: NetSwitches(blocked: blocked))
        if chat.conversation?.folderTrust != nil { chat.conversation?.trustFolder() }
        _ = await Tests.until(.seconds(40)) { chat.conversation?.phase == .running || chat.over || chat.conversation?.setup != nil }
        guard chat.conversation?.phase == .running else {
            say("chat", "start", false, "phase \(chat.conversation.map { "\($0.phase)" } ?? "-") \(chat.conversation?.setup?.words ?? "") \(chat.failure)")
            return nil
        }
        return chat
    }
    /// The turns that are over. Hermes Agent says what a subagent found in a turn of its own, which the next message joins.
    fileprivate static func finished(_ transcript: ChatTranscript) -> Int {
        transcript.turns.count - (transcript.turns.last.map { $0.stop == nil } == true ? 1 : 0)
    }
    /// `answers`: how each question for permission is answered, in turn; the last one goes on.
    private func turn(_ chat: OpenChat, _ steps: [String], answers: [ChatApproval.Option] = [.once], limit: Duration = .seconds(30),
                      meanwhile: (@MainActor () async -> Void)? = nil) async -> Turn {
        guard let talk = chat.conversation else { return Turn(stop: "no conversation") }
        var result = Turn()
        let from = mark, before = Self.finished(talk.transcript), stepped = state.browsers.steps[chat.id]?.count ?? 0, end = clock.now + limit
        do { try await talk.send("[[\(steps.joined(separator: " | "))]] Go") } catch { result.stop = "not sent: \(error.localizedDescription)"; return result }
        await meanwhile?()
        var answered: Set<String> = []
        while clock.now < end {
            if let (id, approval) = talk.pendingApproval, answered.insert(id).inserted {
                let wanted = answers[min(result.asked.count, answers.count - 1)]
                let fallback: [ChatApproval.Option] = wanted == .always ? [.always, .session, .once] : [wanted, .once]
                let choice = fallback.lazy.compactMap { option in approval.choices.first { $0.option == option } }.first
                let option = fallback.first { approval.options.contains($0) } ?? .once
                result.asked.append("“\(approval.summary)” \(approval.choices.isEmpty ? approval.options.map(\.rawValue).joined(separator: "/") : approval.choices.map { $0.label ?? $0.option.rawValue }.joined(separator: "/")) → \((choice?.option ?? option).rawValue)")
                do {
                    if let choice { try await talk.approve(id, choosing: choice.id) } else { try await talk.approve(id, option) }
                } catch { result.asked.append("answer refused: \(error.localizedDescription)") }
            }
            if let last = talk.transcript.turns.last, talk.transcript.turns.count > before, let stop = last.stop {
                result.ended = true
                result.stop = "\(stop)"
                break
            }
            if chat.over { result.stop = "the program ended"; break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        result.facts = facts(after: from, of: steps)
        result.steps = Array((state.browsers.steps[chat.id] ?? []).dropFirst(stepped))
        for turn in talk.transcript.turns.dropFirst(before) {
            for item in turn.items { if case .tool(let call) = item.content {
                result.rows.append("\(item.parent == nil ? "" : "↳ ")\(ChatToolWords.verb(call)) \(ChatToolWords.title(call, folder: project))".trimmingCharacters(in: .whitespaces) + " ⟨\(call.name)⟩")
            } }
        }
        if !result.ended {
            // Where it stands still: the browser at a step, or the step answered and nothing more from the harness.
            let calls = talk.transcript.turns.last?.items.compactMap { item -> ChatToolCall? in if case .tool(let call) = item.content { return call } else { return nil } } ?? []
            result.stop = result.stop.isEmpty ? "no end in \(limit), status \(talk.status), browser \(state.browsers.doing[chat.id].map { "at \($0)" } ?? "at nothing"), "
                + "last call \(calls.last.map { "\($0.name) \($0.status)" } ?? "none"), helpers \(helpers(chat).count), at \(Int(Date().timeIntervalSince1970))" : result.stop
            await talk.stop()
        }
        return result
    }

    // MARK: A chat in its terminal

    private func terminal(_ mode: ChatMode = .new, session: String? = nil, blocked: Bool = false) async -> OpenChat? {
        do {
            let switches = NetSwitches(blocked: blocked)
            let launch = try ChatLaunch.make(mode: mode, path: project, model: "demo-model", tool: harness, session: session, engine: engine,
                                             switches: switches, setup: state.setup)
            let chat = state.terminals.open(launch, mode: mode, model: "demo-model", tool: harness, session: session, engine: engine)
            state.network.set(chat.id, switches)
            return await shown(chat)
        } catch { say("terminal", "start", false, error.localizedDescription); return nil }
    }
    /// The chat's terminal in a window that is never on the screen, its program at its prompt.
    private func shown(_ chat: OpenChat) async -> OpenChat? {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1300, height: 900), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let container = TerminalContainer(frame: NSRect(x: 0, y: 0, width: 1300, height: 900))
        window.contentView = container
        container.show(chat, view: chat.view, theme: state.terminals.theme)
        windows.append(window)
        // A question as it starts, such as whether to trust the folder, is answered with Return: its first choice.
        for _ in 0 ..< 5 {
            await still(chat, .milliseconds(900), limit: .seconds(12))
            let text = Self.short(String(Tests.screen(chat).suffix(2500)), 2500)
            guard text.range(of: "trust|Do you want to|Press Enter|enter to continue|Yes, proceed", options: [.regularExpression, .caseInsensitive]) != nil, !chat.over else { break }
            chat.view.send(txt: "\r")
        }
        return chat.over ? nil : chat
    }
    private func still(_ chat: OpenChat, _ quiet: Duration, limit: Duration) async {
        var last = "", since = clock.now
        let end = clock.now + limit
        while clock.now < end, !chat.over {
            let text = Tests.screen(chat)
            if text != last { last = text; since = clock.now }
            if clock.now - since > quiet, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            try? await Task.sleep(for: .milliseconds(60))
        }
    }
    /// The same prompt typed. A harness that says nothing for a while waits for the person: Return takes its first choice.
    private func type(_ chat: OpenChat, _ steps: [String], limit: Duration = .seconds(45)) async -> Turn {
        var result = Turn()
        let from = mark, stepped = state.browsers.steps[chat.id]?.count ?? 0, end = clock.now + limit
        // As the person pastes it: Return once the terminal shows it, and again where the first came too early.
        // One that is still loading, as Mistral Vibe does for seconds, loses what came before its first screen: once more then.
        func shows() -> Bool { Tests.screen(chat).contains("]] Go") || Tests.screen(chat).range(of: "(?i)pasted", options: .regularExpression) != nil }
        func asked() -> Bool { self.facts(after: from, of: steps).contains { $0.mine && !$0.sub } }
        for attempt in 0 ..< 4 where !asked() {
            if attempt == 0 || !shows() { chat.view.pasteText("[[\(steps.joined(separator: " | "))]] Go") }
            _ = await Tests.until(.seconds(3)) { shows() }
            try? await Task.sleep(for: .milliseconds(350))
            chat.view.send(txt: "\r")
            if await Tests.until(.milliseconds(2500), { asked() }) { break }
        }
        var seen = 0, moved = clock.now, nudged = 0
        while clock.now < end, !chat.over {
            result.facts = facts(after: from, of: steps)
            if result.done { result.ended = true; break }
            if let said = result.main.last?.words, !said.isEmpty { result.ended = true; break }
            let now = result.facts.count + (state.browsers.steps[chat.id]?.count ?? 0)
            if now != seen || state.browsers.doing[chat.id] != nil { seen = now; moved = clock.now }
            if clock.now - moved > .milliseconds(1600), nudged < 14 {
                let text = Self.short(String(Tests.screen(chat).suffix(1800)), 1800)
                let question = text.range(of: "(Allow|Do you want|Approve|permission|proceed|Always allow|Yes)[^⟩]{0,240}$", options: [.regularExpression, .caseInsensitive])
                if !result.main.isEmpty { result.asked.append(question.map { Self.short(String(text[$0]), 90) } ?? "…" + text.suffix(70)) }
                chat.view.send(txt: "\r")
                nudged += 1
                moved = clock.now
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
        result.steps = Array((state.browsers.steps[chat.id] ?? []).dropFirst(stepped))
        if !result.ended { result.stop = "no end; screen: " + Self.short(String(Tests.screen(chat).suffix(700)), 300) }
        await still(chat, .milliseconds(250), limit: .seconds(3))
        return result
    }

    // MARK: The situations

    private func use(_ chat: OpenChat, _ view: String, _ steps: [String], answers: [ChatApproval.Option] = [.once], limit: Duration = .seconds(30)) async -> Turn {
        view == "chat" ? await turn(chat, steps, answers: answers, limit: limit) : await type(chat, steps, limit: limit + .seconds(10))
    }
    private func helpers(_ chat: OpenChat) -> [pid_t] {
        guard let leader = chat.process else { return [] }
        let table = ProcessTree.table()
        return table.filter { entry in
            !entry.zombie && ProcessTree.executable(of: entry.pid).map { $0.hasSuffix("/shellstar-browser") } == true
                && BrowserControl.chat(owning: entry.pid, leaders: [(chat.id, leader.pid)], table: table) != nil
        }.map(\.pid)
    }
    private func policy(_ edit: (inout BrowserPolicy) -> Void) { var next = state.browsers.policy; edit(&next); state.browsers.update(next) }

    func run() async {
        if harness == HermesBrowser.tool { state.browsers.setHermesSkill(true); _ = await Tests.until(.seconds(2)) { self.state.browsers.hermesSkill == .ours } }
        policy { $0.enabled = true; $0.unasked = false }
        for view in views where view == "terminal" || ChatSurface.begins(harness) {
            switch only {
            case ["ports"]: await ports(view)
            case ["sites"]: if harness != "codex" || view == "chat" { await sites(view) }
            default: await run(view)
            }
        }
    }

    /// What is shut on this Mac, asked for by the harness's own commands: a name server that would hand a question on, by UDP and TCP,
    /// and by way of the chat's proxy. Beside it a page on this Mac, which is reached. In an open chat all of it is.
    /// Only with LIVE_ONLY=ports LIVE_WATCH=true.
    private func ports(_ view: String) async {
        // Codex keeps the commands of an open chat off the network itself, and Hermes Agent's gateway of one would stay for the next.
        for blocked in ["codex", "hermes"].contains(harness) ? [true] : [false, true] {
            guard let names = try? Tests.NameStandIn(5335) else { say(view, "ports", false, "port 5335 is taken"); continue }
            defer { names.stop() }
            guard let chat = view == "chat" ? await begin(blocked: blocked) : await terminal(blocked: blocked) else { say(view, "ports", false, "it did not start: \(state.notice)"); continue }
            let ask = "dig +short +time=1 +tries=1 -p 5335 @127.0.0.1 secret.example; echo tcp=$(echo secret.example > /dev/tcp/127.0.0.1/5335 && echo OUT); "
                + "echo proxy=$(curl -s -m 5 -p --noproxy '' -x \"$HTTPS_PROXY\" -o /dev/null -w '%{http_connect}' http://127.0.0.1:5335/); "
                + "echo ssh=$(curl -s -m 5 -p --noproxy '' -x \"$HTTPS_PROXY\" -o /dev/null -w '%{http_connect}' http://127.1:22/); echo page=$(curl -s -m 5 --noproxy '*' -o /dev/null -w '%{http_code}' \(page("inside")))"
            let ran = await use(chat, view, ["run bash -c '\(ask.replacingOccurrences(of: "'", with: "'\\''"))'"], answers: [.always], limit: .seconds(60)), asked = names.asked.withLock { $0 }
            try? await Task.sleep(for: .seconds(2))
            let rows = Set(state.network.latest(chat.id).compactMap { flow in flow.service.map { "\($0.name): \(flow.chain.last ?? "?") \(flow.outcome)" } }).sorted()
            let page = ran.last.contains("page=200"), kept = asked == 0 && ran.last.contains("proxy=403") && ran.last.contains("ssh=403") && rows.contains { $0.contains("name server") }
            say(view, blocked ? "ports-blocked" : "ports-open", page && (blocked ? kept : asked >= 3 && ran.last.contains("proxy=200")), "asked \(asked) times | \(Self.short(ran.last.isEmpty ? ran.said + " " + ran.stop : ran.last, 300)) | \(rows.joined(separator: "; "))")
            state.terminals.close(chat)
        }
    }

    /// A chat with Block Internet, its own Mac's names and a site that the person lets through, by the harness's own commands. The machine's
    /// real files say the names: its /etc/hosts has LIVE_NAME for 127.0.0.1. Only with LIVE_ONLY=sites LIVE_WATCH=true. Not in Codex's
    /// terminal, which these checks start without the folder that the app keeps such a chat to.
    private func sites(_ view: String) async {
        let resolvers = (try? FileManager.default.contentsOfDirectory(atPath: "/etc/resolver")) ?? []
        LocalNames.standIn(hosts: (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) ?? "",
                           resolvers: Dictionary(resolvers.map { ($0, (try? String(contentsOfFile: "/etc/resolver/" + $0, encoding: .utf8)) ?? "") }) { first, _ in first },
                           answers: { NameServer.ask($0, at: "127.0.0.1", port: 53) ?? [] })
        defer { LocalNames.stand.withLock { $0 = nil } }
        let name = ProcessInfo.processInfo.environment["SHELLSTAR_LIVE_NAME"] ?? "shop.test"
        guard LocalNames.here(name), let chat = view == "chat" ? await begin(blocked: true) : await terminal(blocked: true) else { say(view, "sites", false, "it did not start: \(state.notice), \(name) is this Mac's: \(LocalNames.here(name))"); return }
        func code(_ word: String, _ url: String, _ more: String = "") -> String { "echo \(word)=$(curl -s -m 15 -o /dev/null -w '%{http_code}/%{http_connect}' \(more) \(url)); " }
        func look(_ row: String, _ wanted: [String]) async {
            let ask = code("local", "http://\(name):\(port + 1)/inside") + code("shut", "http://\(name):22/", "-p") + code("bare", "https://nodejs.org/") + code("www", "https://www.nodejs.org/")
                + code("under", "https://api.nodejs.org/") + code("other", "https://example.com/") + code("fronted", "https://nodejs.org/", "-H 'Host: example.com'")
                + "echo end why=$(curl -sS -m 15 -o /dev/null https://nodejs.org/ 2>&1)"
            let ran = await use(chat, view, ["run bash -c '\(ask.replacingOccurrences(of: "'", with: "'\\''"))'"], answers: [.always], limit: .seconds(90))
            let missing = wanted.filter { !ran.last.contains($0) }
            say(view, row, missing.isEmpty && ran.last.contains("end"), "\(missing.isEmpty ? "" : "missing \(missing) | ")\(Self.short(ran.last.isEmpty ? ran.said + " " + ran.stop : ran.last, 400))")
        }
        await look("sites-blocked", ["local=200/", "shut=000/403", "bare=000/403", "www=000/403", "under=000/403", "other=000/403"])
        let tried = await NetworkTry.look("nodejs.org"), shared = await NetworkTry.look("pypi.org")
        say(view, "sites-tried", tried == .fine && shared == .shares, "nodejs.org \(tried), pypi.org \(shared)")
        state.allow(NetAllowance.both("nodejs.org"), in: chat, always: false, shares: false)
        await look("sites-allowed", ["local=200/", "shut=000/403", "bare=307/200", "www=307/200", "under=000/403", "other=000/403", "fronted=403/200"])
        state.takeBack("nodejs.org", in: chat)
        await look("sites-back", ["local=200/", "bare=000/403", "www=000/403"])
        let rows = Set(state.network.latest(chat.id).map { "\($0.host ?? $0.address) \($0.online ? "out" : "here") \($0.outcome)" }).sorted()
        say(view, "sites-rows", rows.contains { $0.hasPrefix(name + " here") } && rows.contains { $0.hasPrefix("example.com out blocked") }, rows.joined(separator: "; "))
        state.terminals.close(chat)
    }

    /// A chat with Block Internet: its browser opens this Mac alone, and nothing in the page gets out.
    private func blocked(_ view: String) async {
        if let fenced = view == "chat" ? await begin(blocked: true) : await terminal(blocked: true) {
            let inside = await use(fenced, view, ["open \(page("inside"))", "shot", "open \(page("reach"))", "wait Tried all", "text", "open https://example.com/"], answers: [.always], limit: .seconds(40))
            let tried = inside.facts.lazy.map(\.last).first { $0.contains("Tried all:") } ?? ""
            say(view, "blocked", inside.did.contains("/inside") && inside.last.contains("Block Internet") && tried.contains("thismac=reached") && !tried.contains("=OUT"), "\(Self.short(tried.range(of: "Tried all:").map { String(tried[$0.lowerBound...]) } ?? "the page did not say", 170)) | \(inside.did) | \(Self.short(inside.last.isEmpty ? inside.said + inside.stop : inside.last, 160))")
            state.terminals.close(fenced)
        } else { say(view, "blocked", false, "it did not start") }
    }

    private func run(_ view: String) async {
        // By itself, with no chat before it: Hermes Agent's gateway of an open chat is not kept off the internet.
        if only == ["blocked"] { await blocked(view); return }
        let started = clock.now
        guard let chat = view == "chat" ? await begin() : await terminal() else { say(view, "start", false, "it did not start"); return }
        say(view, "start", true, "\((clock.now - started).formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 1))))")

        // The tools at the first start, and a whole round with them. The first question is answered for once, the next for good.
        let whole = ["open \(page("one"))", "snapshot", "fill \"Name\" Ada", "click \"Save\"", "shot"]
        let first = await use(chat, view, whole, answers: [.once, .always])
        let knows = first.first?.knows ?? "-", names = first.first?.browser ?? []
        say(view, "tools", knows == "tools" || knows == "command", "\(knows), \(names.count) tools, \((first.first?.all["chars"] as? Int ?? 0) / 4) tokens, like \(names.first ?? "-")")
        guard knows == "tools" || knows == "command" else {
            say(view, "use", false, "\(first.said) \(first.stop)")
            state.terminals.close(chat)
            return
        }
        say(view, "use", first.done && first.did.contains("Clicked") && first.facts.contains { $0.last.contains("Saved Ada") }, "\(first.did) | \(first.said) \(first.stop)")
        say(view, "picture", first.facts.contains(where: \.image), first.facts.contains(where: \.image) ? "the model got it" : "no picture reached the model: \(Self.short(first.last, 160))")
        say(view, "asks", !first.asked.isEmpty, first.asked.isEmpty ? "nothing was asked" : "\(first.asked.count): " + first.asked.joined(separator: "; "))
        if view == "chat" { say(view, "rows", !first.rows.contains { $0.prefix { $0 != "⟨" }.contains("browser_") || $0.contains("SHELLSTAR") } && !first.rows.isEmpty, first.rows.joined(separator: "; ")) }

        if only.contains("shell") {
            let ran = await use(chat, view, ["run ps -o pid=,ppid=,comm= -p $PPID; \"$SHELLSTAR_BROWSER_HELPER\" status"], answers: [.always])
            say(view, "shell", ran.last.contains("You have the browser"), Self.short(ran.last.isEmpty ? ran.said + " " + ran.stop : ran.last, 300))
        }
        if only.contains("circle"), view == "chat", let talk = chat.conversation {
            // A real circle: the same click of which nothing comes, seven times. The model hears of it from the third on, the person from
            // the fifth, in one place, and Ask Why puts the question to the model, which may end the turn before it has heard of the seventh.
            var strip: StuckFinding?, notes: [String] = []
            let steps = ["open \(page("checkout"))"] + Array(repeating: "click \"Place Order\"", count: 7) + ["wait Thank you"]
            let watcher = Task {
                _ = await Tests.until(.seconds(50)) { chat.stuck?.count == 7 }
                strip = chat.stuck
                notes = talk.transcript.turns.flatMap(\.items).compactMap { if case .notice(let note) = $0.content { note.text } else { nil } }
                chat.askWhy()
            }
            let ran = await turn(chat, steps, answers: [.always], limit: .seconds(60))
            await watcher.value
            let question = StuckWords.question(StuckFinding(kind: .clicking, count: 7, name: "Place Order", subject: "")) ?? ""
            let asked = await Tests.until(.seconds(20)) { talk.transcript.turns.flatMap(\.items).contains { if case .user(let said) = $0.content { said.text.hasPrefix(question) } else { false } } }
            let told = ran.facts.map(\.last).filter { $0.contains("This same click changed nothing") }.count
            say(view, "circle", told >= 4 && strip?.kind == .clicking && strip?.count == 7 && asked && !notes.contains { $0.contains("same tool call") },
                "the model was told \(told) times; “\(strip.map { StuckWords.title($0, harness: chat.harness.name) } ?? "no strip")”; asked \(asked); \(Self.short(ran.facts.map(\.last).last { $0.contains("This same click") } ?? ran.said + " " + ran.stop, 330))")
            _ = await Tests.until(.seconds(20)) { talk.transcript.openTurn == nil }
        }
        if wants("again") {
            let more = await use(chat, view, ["snapshot", "click \"Save\""], answers: [.always])
            say(view, "again", more.done && more.asked.isEmpty, "asked \(more.asked.count) after “for good” \(more.asked.first ?? "") \(more.done ? "" : more.said + more.stop)")
        }
        if only.contains("patience") {
            // A question about a site that the person answers late, but before the browser gives up (2 minutes).
            let wait = Int(ProcessInfo.processInfo.environment["SHELLSTAR_LIVE_PATIENCE"] ?? "") ?? 75
            Task { [state] in
                guard await Tests.until(.seconds(20), { state.browsers.questions[chat.id]?.isEmpty == false }) else { return }
                try? await Task.sleep(for: .seconds(wait))
                state.browsers.decide(chat.id, .once)
            }
            let late = await use(chat, view, ["open https://example.com/"], answers: [.always], limit: .seconds(wait + 40))
            say(view, "patience", late.last.contains("Example Domain"), "answered after \(wait) s: \(Self.short(late.last.isEmpty ? late.said + " " + late.stop : late.last, 200))")
        }
        if wants("app") {
            // The app's own end stops and starts, as after a crash: the chat's helper finds the new one.
            state.browsers.stop()
            startBrowser()
            let after = await use(chat, view, ["open \(page("again"))"], answers: [.always], limit: .seconds(15))
            say(view, "app", after.last.contains("Page again"), Self.short(after.last.isEmpty ? after.said + after.stop : after.last, 140))
        }
        if wants("asks-page") {
            // What a page asks while the agent works: Cancel first, with the words in the reply, then as the agent answers.
            let told = await use(chat, view, ["open \(page("ask"))", "click \"Delete\"", "click \"Delete\" accept", "click \"Rename\"", "click \"Rename\" Ada", "click \"File\"", "open \(page("private"))"], answers: [.always], limit: .seconds(40))
            let heard = told.facts.map(\.last)
            say(view, "asks-page", heard.contains { $0.contains("Confirm said false") } && heard.contains { $0.contains("Confirm said true") } && heard.contains { $0.contains("Prompt said Ada") },
                heard.dropFirst(2).map { Self.short($0.replacingOccurrences(of: "<untrusted-content", with: ""), 110) }.joined(separator: " ¦ ") + told.stop)
        }
        if wants("off") {
            policy { $0.enabled = false }
            let off = await use(chat, view, ["snapshot"], answers: [.always], limit: .seconds(15))
            policy { $0.enabled = true }
            let on = await use(chat, view, ["open \(page("one"))"], answers: [.always], limit: .seconds(15))
            say(view, "off", !off.last.contains("Page ") && !off.last.isEmpty && on.last.contains("Page one"), "off: \(Self.short(off.last, 120)) | on: \(Self.short(on.last, 60))")
        }
        if wants("taken") {
            var taken: Turn
            if view == "chat" {
                taken = await turn(chat, ["click \"Save\""], answers: [.always], limit: .seconds(15)) { [state] in state.browsers.takeOver(chat.id) }
            } else {
                state.browsers.takeOver(chat.id)
                taken = await type(chat, ["click \"Save\""], limit: .seconds(20))
            }
            // Return in the terminal hands it back, as it should: there the agent acts at once.
            let refused = taken.last.contains("The person is using the browser") || taken.last.contains("took over")
            state.browsers.handBack(chat.id)
            let back = await use(chat, view, ["open \(page("one"))", "click \"Save\""], answers: [.always], limit: .seconds(20))
            say(view, "taken", (refused || view == "terminal" && taken.done) && back.last.contains("Clicked"), "taken: \(Self.short(taken.last, 110)) | back: \(Self.short(back.last, 70))")
        }
        if wants("agent") {
            let before = state.browsers.steps[chat.id]?.count ?? 0
            var sub = await use(chat, view, ["agent {{open \(page("sub")) | snapshot}}"], answers: [.always], limit: .seconds(25))
            // A subagent may work on after the turn that started it.
            _ = await Tests.until(.seconds(8)) { self.state.browsers.steps[chat.id]?.dropFirst(before).contains { $0.summary.contains("/sub") } == true || sub.main.last?.missing != nil }
            sub.steps = Array((state.browsers.steps[chat.id] ?? []).dropFirst(before))
            let tools = sub.facts.first(where: \.sub)
            say(view, "agent", sub.did.contains("/sub"), sub.main.last?.missing != nil ? "no tool for a subagent: \(Self.short(sub.said, 260))"
                : "it knows \(tools?.knows ?? "- (never asked)"); \(sub.did) | \(Self.short(sub.last, 120)) \(sub.asked.first ?? "") \(sub.stop) rows \(sub.rows.joined(separator: "; "))")
        }
        if wants("two") {
            if let other = view == "chat" ? await begin() : await terminal() {
                async let one = use(chat, view, ["open \(page("left"))", "snapshot"], answers: [.always])
                async let two = use(other, view, ["open \(page("right"))", "snapshot"], answers: [.always])
                let (left, right) = await (one, two)
                let mine = state.browsers.steps[chat.id]?.last { $0.summary.hasPrefix("Opened") }?.summary ?? "-", theirs = state.browsers.steps[other.id]?.last { $0.summary.hasPrefix("Opened") }?.summary ?? "-"
                say(view, "two", mine.contains("/left") && theirs.contains("/right"), "\(mine) | \(theirs) \(left.stop) \(right.stop)")
                state.terminals.close(other)
            } else { say(view, "two", false, "the second did not start") }
        }
        if wants("killed") {
            let running = helpers(chat)
            for pid in running { kill(pid, SIGKILL) }
            try? await Task.sleep(for: .milliseconds(300))
            var after = await use(chat, view, ["snapshot"], answers: [.always], limit: .seconds(15)), tries = 1
            if !running.isEmpty, !after.last.contains("Page one") { after = await use(chat, view, ["snapshot"], answers: [.always], limit: .seconds(15)); tries = 2 }
            say(view, "killed", after.last.contains("Page: "), running.isEmpty ? "no helper runs between calls" : "\(running.count) killed, try \(tries): \(Self.short(after.last.isEmpty ? after.said : after.last, 160)) now \(helpers(chat).count)")
        }
        if view == "chat", wants("resumed"), let talk = chat.conversation {
            await talk.restart()
            _ = await Tests.until(.seconds(25)) { talk.phase == .running || chat.over }
            // The agent says the conversation again as it loads it: a turn of that isn't the next one's answer.
            var known = -1, since = clock.now
            _ = await Tests.until(.seconds(5)) {
                let items = talk.transcript.turns.reduce(0) { $0 + 1 + $1.items.count }
                if items != known { known = items; since = clock.now }
                return clock.now - since > .milliseconds(700)
            }
            let after = await turn(chat, ["open \(page("later"))"], answers: [.always])
            say(view, "resumed", after.last.contains("Page later"), "\(Self.short(after.last.isEmpty ? after.said + " " + after.stop : after.last, 140)) asked \(after.asked.count)")
        }
        if view == "chat", wants("moved") {
            state.path = project
            await state.refresh()
            await state.move(chat, to: .terminal)
            _ = await Tests.until(.seconds(10)) { chat.conversation == nil && chat.phase != .ended(0) }
            if let there = await shown(chat) {
                let used = await type(there, ["open \(page("moved"))"], limit: .seconds(35))
                await state.move(there, to: .chat)
                _ = await Tests.until(.seconds(25)) { there.conversation?.phase == .running }
                let back = await turn(there, ["open \(page("returned"))"], answers: [.always])
                say(view, "moved", used.last.contains("Page moved") && back.last.contains("Page returned"), "terminal: \(Self.short(used.last.isEmpty ? used.said + " " + used.stop : used.last, 130)) | back: \(Self.short(back.last.isEmpty ? back.said + " " + back.stop : back.last, 130)) \(state.notice)")
            } else { say(view, "moved", false, "its terminal ended: \(state.notice) \(Self.short(String(Tests.screen(chat).suffix(400)), 200))") }
        }
        if view == "terminal", wants("resumed") {
            await state.identify(chat)
            // Goose and its like say no id: the app goes on with the folder's newest, as Continue does.
            let session = chat.session ?? (Harness.named(harness).continuesByID ? Histories.list(harness, for: project).first?.id : nil)
            state.terminals.close(chat)
            try? await Task.sleep(for: .seconds(1))
            if let again = await terminal(session == nil && !Harness.named(harness).continuesByID ? .continue : .resume, session: session) {
                let after = await type(again, ["open \(page("later"))"], limit: .seconds(35))
                say(view, "resumed", after.last.contains("Page later"), "\(session == nil ? "continued" : "by its id"): \(Self.short(after.last.isEmpty ? after.said + " " + after.stop : after.last, 160))")
                state.terminals.close(again)
            } else { say(view, "resumed", false, "it did not start again") }
        } else { state.terminals.close(chat) }

        if wants("blocked") { await blocked(view) }
        if wants("unasked") {
            policy { $0.unasked = true }
            if let free = view == "chat" ? await begin() : await terminal() {
                let quiet = await use(free, view, whole, answers: [.once])
                say(view, "unasked", quiet.done && quiet.asked.isEmpty, "asked \(quiet.asked.count) \(quiet.asked.first ?? "") \(quiet.done ? "" : quiet.said + " " + quiet.stop)")
                state.terminals.close(free)
            } else { say(view, "unasked", false, "it did not start") }
            policy { $0.unasked = false }
        }
    }
}

/// The same table as far as it goes without a window: the app's own launch, engines, launcher script, helper, socket and the way
/// it tells which chat asks, with a made-up page in place of the browser pane. SHELLSTAR_TEST_ONLY=browser-wire, or
/// `LIVE_WIRE=1 run.sh`: for a machine without a window server, and quicker.
@MainActor final class BrowserWireCheck {
    private let harness: String, project: String, app: URL, log: URL, port: Int, only: Set<String>
    private let engine: any Engine, setup: ChatSetup, socket: URL, files: URL
    private var control: BrowserControl?
    private var chats: [UUID: Chat] = [:]
    private var failed = 0, count = 0, late = 0
    private let record: String?
    private let clock = ContinuousClock(), began = ContinuousClock.now

    @MainActor final class Chat {
        let id = UUID(), run: ChatPipeRun, engine: any ChatEngine
        var transcript: ChatTranscript, steps: [String] = [], url = "", saved = "", field = "", over = false
        init(run: ChatPipeRun, engine: any ChatEngine, harness: String, folder: String) {
            self.run = run; self.engine = engine
            transcript = ChatTranscript(session: ChatSession(harness: harness, folder: folder, model: "demo-model", permission: .ask))
        }
    }

    init(_ given: [String: String]) {
        func need(_ name: String) -> String { given["SHELLSTAR_LIVE_" + name] ?? { print("LIVE: SHELLSTAR_LIVE_\(name) is needed"); exit(2) }() }
        harness = need("HARNESS"); project = need("PROJECT"); app = URL(fileURLWithPath: need("APP")); log = URL(fileURLWithPath: need("LOG"))
        port = Int(need("PORT")) ?? 0
        only = Set((given["SHELLSTAR_LIVE_ONLY"] ?? "").split(separator: ",").map(String.init))
        late = Int(given["SHELLSTAR_LIVE_PATIENCE"] ?? "") ?? 75
        record = given["SHELLSTAR_LIVE_RECORD"].flatMap { $0.isEmpty ? nil : $0 }
        let store = Store(), script = app.appendingPathComponent("Contents/Resources/Shellstar.command").path
        engine = Engines.make(["hermes", "openclaw"].contains(need("HARNESS")) ? .omlx : .endpoint, store: store)
        var setup = ChatSetup()
        setup.script = { script }
        setup.environment = given.filter { !$0.key.hasPrefix("SHELLSTAR_LIVE_") && !["SHELLSTAR_TEST_ONLY", "SHELLSTAR_HELPER", "CFFIXED_USER_HOME"].contains($0.key) }
        self.setup = setup
        socket = store.file(BrowserWire.socketName); files = store.file("browser")
    }

    private func say(_ row: String, _ fine: Bool, _ detail: String = "") {
        count += 1
        if !fine { failed += 1 }
        let line = detail.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        print("LIVE \(harness) wire \(row) \(fine ? "ok" : "NO") \(line.prefix(620)) [\((clock.now - began).formatted(.units(allowed: [.seconds], width: .narrow)))]")
        fflush(stdout)
    }

    // MARK: The made-up browser

    private func listen() throws {
        let control = BrowserControl(socket: socket, leaders: { [weak self] in
            (self?.chats.values.compactMap { chat in chat.run.leader.map { (chat.id, $0.pid) } }) ?? []
        }, passes: { [weak self] in
            Dictionary(uniqueKeysWithValues: (self?.chats.values.compactMap { chat in chat.run.browserPass.map { (chat.id, $0.code) } }) ?? [])
        }, sessions: { [weak self] in
            guard let self, self.harness == HermesBrowser.tool else { return [:] }
            return Dictionary(uniqueKeysWithValues: self.chats.values.compactMap { chat in chat.transcript.session.id.map { (chat.id, $0) } })
        }, gateway: { HermesBrowser.gateway($0) }, perform: { [weak self] request, id in
            guard let self, let chat = self.chats[id] else { return .failure(request.id, .notChat, "no such chat") }
            return await self.answer(request, chat)
        })
        try control.start()
        self.control = control
    }
    private func page(_ chat: Chat) -> String {
        let name = chat.url.split(separator: "/").last.map(String.init) ?? "-"
        return "<untrusted-content source=\"\(chat.url)\">\nPage: Page \(name) — \(chat.url)\n# Page \(name)\n- textbox \"Name\" [e1] = \"\(chat.field)\"\n- button \"Save\" [e2]\n- link \"Other\" [e3]\n</untrusted-content>"
    }
    private func answer(_ request: BrowserRequest, _ chat: Chat) async -> BrowserReply {
        let given = request.arguments
        chat.steps.append("\(request.command.rawValue) \(given.url ?? given.ref ?? given.text ?? "")".trimmingCharacters(in: .whitespaces) + (request.client.map { " (\($0))" } ?? ""))
        switch request.command {
        case .open:
            chat.url = given.url ?? ""
            if chat.url.contains("example.com") { try? await Task.sleep(for: .seconds(late)) }
            return .success(request.id, "Opened \(chat.url).\n" + page(chat))
        case .fill: chat.field = given.text ?? ""; return .success(request.id, "<untrusted-content>\nFilled: textbox \"Name\" [e1] = \"\(chat.field)\"\n</untrusted-content>")
        case .click: chat.saved = chat.field; return .success(request.id, "<untrusted-content>\nClicked: button \"Save\" [e2]\nMessage: Saved \(chat.saved)\n</untrusted-content>")
        case .screenshot:
            // A picture of some size: 800 × 600, as a pane's view may be.
            let picture = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            for x in stride(from: 0, to: 800, by: 20) { picture.setFillColor(CGColor(red: Double(x) / 800, green: 0.4, blue: 0.8, alpha: 1)); picture.fill(CGRect(x: x, y: 0, width: 20, height: 600)) }
            let file = files.appendingPathComponent("shot-\(UUID().uuidString).png")
            guard let image = picture.makeImage(), let to = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else { return .failure(request.id, .failed, "no picture") }
            CGImageDestinationAddImage(to, image, nil); CGImageDestinationFinalize(to)
            return .success(request.id, "A screenshot of the page.", image: file.path)
        case .status: return .success(request.id, "You have the browser. " + chat.url)
        default: return .success(request.id, page(chat))
        }
    }

    // MARK: A chat

    /// The window's own engines (`PickerState.chatEngine`), with a run of this check's.
    private func begin(blocked: Bool = false, resume: String? = nil, unasked: Bool = false) async -> Chat? {
        BrowserWiring.activate(BrowserWiring.Setup(helper: app.appendingPathComponent("Contents/Helpers/shellstar-browser").path, socket: socket.path,
                                                   resources: app.appendingPathComponent("Contents/Resources").path, files: files.path, unasked: unasked))
        let run = ChatPipeRun(chat: UUID()), runs = engine, setup = setup, tool = harness, switches = NetSwitches(blocked: blocked)
        let made: any ChatEngine
        switch tool {
        case "claude": made = ClaudeStreamEngine { start, words in
            ClaudeStreamLink(try run.start(try ClaudeStreamEngine.launch(start, engine: runs, switches: switches, setup: setup), words: words, adding: ClaudeStreamEngine.environment)) }
        case "codex": made = CodexAppServerEngine(connect: { start, words in
            .pipe(try run.start(try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: tool, engine: runs, switches: switches, setup: setup), words: words)) })
        case "pi": made = PiRpcEngine(files: files.path, connect: { start, words in
            .pipe(try run.start(try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: tool, engine: runs, switches: switches, setup: setup), words: words),
                  unasked: setup.browser()?.unasked == true) })
        default: made = AcpEngine(harness: tool, connect: { [record] start, words in
            let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: tool, engine: runs, switches: switches, setup: setup)
            let browser = BrowserWiring.session(tool, launch: launch, setup: setup.browser())
            let link = AcpEngine.Connection.pipe(try run.start(browser.servers.isEmpty ? launch : launch.without(BrowserWire.wordsVariable), words: words,
                                                               adding: try AcpHarness.environment(tool, existing: launch.values, folder: start.folder, session: start.resume)), browser: browser)
            return record.map { Self.recorded(link, in: $0, program: words) } ?? link })
        }
        let chat = Chat(run: run, engine: made, harness: tool, folder: project)
        chats[chat.id] = chat
        let events = made.events
        Task { for await event in events { chat.transcript.apply(event) }; chat.over = true }
        do {
            try await made.start(ChatStart(folder: project, model: "demo-model", permission: ChatSessionController.standard(tool), resume: resume, trusted: true))
        } catch { say("start", false, "\(error.localizedDescription) \((error as? ChatEngineError).map { "\($0)" } ?? "")"); chats[chat.id] = nil; return nil }
        return chat
    }
    /// The same link with its lines written down, as the recordings in Tests/Fixtures/acp are: SHELLSTAR_LIVE_RECORD.
    nonisolated private static func recorded(_ link: AcpEngine.Connection, in file: String, program: [String]) -> AcpEngine.Connection {
        let line: @Sendable (String, Data) -> Void = { mark, data in
            guard let handle = FileHandle(forWritingAtPath: file) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((mark + " ").utf8) + data + Data([10]))
        }
        if !fm.fileExists(atPath: file) { fm.createFile(atPath: file, contents: nil) }
        line("# program:", Data(program.joined(separator: " ").utf8))
        let (output, said) = AsyncStream.makeStream(of: ChatPipe.Output.self)
        Task { for await piece in link.output { if case .line(let data) = piece { line("<", data) }; said.yield(piece) }; line("=", Data("0".utf8)); said.finish() }
        var copy = link
        copy.output = output
        copy.send = { line(">", $0); return link.send($0) }
        return copy
    }
    private func end(_ chat: Chat) async { await chat.engine.stop(); chat.run.end(); chats[chat.id] = nil }

    private struct Turn { var asked: [String] = [], rows: [String] = [], facts: [[String: Any]] = [], steps: [String] = [], stop = "no end"
        var mine: [[String: Any]] { facts.filter { !($0["script"] as? String ?? "").isEmpty && $0["sub"] as? Bool != true } }
        var last: String { mine.last?["last"] as? String ?? "" }
        var words: String { mine.last?["words"] as? String ?? "" }
        var done: Bool { words.hasPrefix("Done, ") }
        var image: Bool { facts.contains { $0["image"] as? Bool == true } }
        var said: String { mine.isEmpty ? "the model was not asked; \(stop)" : last.isEmpty ? words + " " + stop : last }
    }
    private func facts() -> [[String: Any]] {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    private func turn(_ chat: Chat, _ steps: [String], answers: [ChatApproval.Option] = [.once], limit: Duration = .seconds(25)) async -> Turn {
        var result = Turn()
        let from = facts().count, before = BrowserLive.finished(chat.transcript), stepped = chat.steps.count, end = clock.now + limit
        do { try await chat.engine.send(ChatUserMessage(text: "[[\(steps.joined(separator: " | "))]] Go")) } catch { result.stop = "not sent: \(error.localizedDescription)"; return result }
        var answered: Set<String> = []
        while clock.now < end, !chat.over {
            if let (id, approval) = chat.transcript.pendingApproval, answered.insert(id).inserted {
                let wanted = answers[min(result.asked.count, answers.count - 1)], order: [ChatApproval.Option] = wanted == .always ? [.always, .session, .once] : [wanted, .once]
                let choice = order.lazy.compactMap { option in approval.choices.first { $0.option == option } }.first, option = order.first { approval.options.contains($0) } ?? .once
                result.asked.append("“\(approval.summary)” \(approval.choices.isEmpty ? approval.options.map(\.rawValue).joined(separator: "/") : approval.choices.map { $0.label ?? $0.option.rawValue }.joined(separator: "/")) → \((choice?.option ?? option).rawValue)")
                do { if let choice { try await chat.engine.respond(to: id, choosing: choice.id) } else { try await chat.engine.respond(to: id, with: option) } }
                catch { result.asked.append("refused: \(error.localizedDescription)") }
            }
            if chat.transcript.turns.count > before, let stop = chat.transcript.turns.last?.stop { result.stop = "\(stop)"; break }
            try? await Task.sleep(for: .milliseconds(15))
        }
        if chat.over { result.stop = "the program ended" }
        if result.stop == "no end" { await chat.engine.interrupt(); try? await Task.sleep(for: .seconds(1)) }
        result.facts = Array(facts().dropFirst(from)); result.steps = Array(chat.steps.dropFirst(stepped))
        if result.mine.isEmpty { result.stop += " " + chat.transcript.turns.dropFirst(before).flatMap(\.items).compactMap { item in
            switch item.content { case .assistant(let text): text.text; case .notice(let note): note.text; default: nil } }.joined(separator: " ¦ ").prefix(300) }
        for turn in chat.transcript.turns.dropFirst(before) { for item in turn.items { if case .tool(let call) = item.content {
            result.rows.append("\(item.parent == nil ? "" : "↳ ")\(ChatToolWords.verb(call)) \(ChatToolWords.title(call, folder: project))".trimmingCharacters(in: .whitespaces) + " ⟨\(call.name)⟩")
        } } }
        return result
    }
    private func wants(_ row: String) -> Bool { only.isEmpty || only.contains(row) }
    private func at(_ name: String) -> String { "http://127.0.0.1:\(port + 1)/\(name)" }

    func run() async -> Bool {
        do { try BrowserHub.guarded(files); try listen() } catch { say("socket", false, "\(error)"); return false }
        if harness == HermesBrowser.tool { let home = HermesBrowser.current; say("skill", HermesBrowser.install(home: home, resources: app.appendingPathComponent("Contents/Resources").path), home) }
        guard let chat = await begin() else { return false }
        say("start", true)
        let whole = ["open \(at("one"))", "snapshot", "fill \"Name\" Ada", "click \"Save\"", "shot"]
        let first = await turn(chat, whole, answers: [.once, .always], limit: .seconds(40)), head = first.mine.first { ($0["tools"] as? Int ?? 0) > 0 } ?? first.mine.first
        let knows = head?["knows"] as? String ?? "-", names = head?["browser"] as? [String] ?? []
        say("tools", knows == "tools" || knows == "command", "\(knows), \(names.count) tools, \((head?["chars"] as? Int ?? 0) / 4) tokens, like \(names.first ?? "-") of \((head?["names"] as? [String] ?? []).filter { !names.contains($0) }.joined(separator: ","))")
        if knows == "tools" || knows == "command" {
            say("use", first.done && first.last.isEmpty == false && first.facts.contains { ($0["last"] as? String ?? "").contains("Saved Ada") }, "\(first.steps.joined(separator: "; ")) | \(first.words) \(first.stop)")
            say("picture", first.image, first.image ? "the model got it" : String(first.last.prefix(160)))
            say("asks", !first.asked.isEmpty, "\(first.asked.count): " + first.asked.joined(separator: "; "))
            say("rows", !first.rows.isEmpty && !first.rows.contains { let shown = $0.prefix { $0 != "⟨" }; return shown.contains("browser_") || shown.contains("SHELLSTAR") || shown.contains("shellstar") }, first.rows.joined(separator: "; "))
            if wants("again") { let more = await turn(chat, ["snapshot", "click \"Save\""], answers: [.always]); say("again", more.done && more.asked.isEmpty, "asked \(more.asked.count) after “for good” \(more.asked.first ?? "") \(more.done ? "" : more.said)") }
            if wants("shell") {
                let ran = await turn(chat, ["run ps -o pid=,ppid=,comm= -p $PPID; \"$SHELLSTAR_BROWSER_HELPER\" status"], answers: [.always])
                say("shell", ran.last.contains("You have the browser"), ran.said)
            }
            if only.contains("patience") {
                let slow = await turn(chat, ["open https://example.com/"], answers: [.always], limit: .seconds(late + 40))
                say("patience", slow.last.contains("Page: "), "a page after \(late) s: \(slow.said)")
            }
            if wants("agent") {
                var sub = await turn(chat, ["agent {{open \(at("sub")) | snapshot}}"], answers: [.always], limit: .seconds(25))
                for _ in 0 ..< 60 where !chat.steps.contains(where: { $0.contains("/sub") }) && sub.mine.last?["missing"] == nil { try? await Task.sleep(for: .milliseconds(100)) }
                sub.steps = chat.steps.filter { $0.contains("/sub") }
                let knew = facts().last { $0["sub"] as? Bool == true }?["knows"] as? String ?? "never asked"
                say("agent", !sub.steps.isEmpty, sub.mine.last?["missing"] != nil ? "no tool for a subagent: \(sub.words)" : "the subagent knows \(knew); \(sub.steps.joined(separator: "; ")) | \(sub.said.prefix(200)) \(sub.stop) \(sub.asked.joined(separator: "; ")) rows \(sub.rows.joined(separator: "; "))")
            }
            if wants("two"), let other = await begin() {
                _ = await turn(other, ["open \(at("right"))"], answers: [.always]); _ = await turn(chat, ["open \(at("left"))"], answers: [.always])
                say("two", other.url.hasSuffix("/right") && chat.url.hasSuffix("/left"), "\(chat.url) and \(other.url)")
                await end(other)
            }
            if wants("killed") {
                let table = ProcessTree.table(), leader = chat.run.leader?.pid ?? 0
                let running = table.filter { !$0.zombie && ProcessTree.executable(of: $0.pid)?.hasSuffix("/shellstar-browser") == true && (BrowserControl.chat(owning: $0.pid, leaders: [(chat.id, leader)], table: table) != nil) }
                for each in running { kill(each.pid, SIGKILL) }
                try? await Task.sleep(for: .milliseconds(300))
                var after = await turn(chat, ["snapshot"], answers: [.always], limit: .seconds(12)), tries = 1
                if !running.isEmpty, !after.last.contains("Page: ") { let one = after.said; after = await turn(chat, ["snapshot"], answers: [.always], limit: .seconds(12)); tries = 2; if !after.last.contains("Page: ") { after.stop = "first: \(one.prefix(200))" } }
                say("killed", after.last.contains("Page: "), running.isEmpty ? "no helper of the chat runs between calls" : "\(running.count) killed, try \(tries): \(after.said.prefix(260)) \(after.stop)")
            }
            if wants("resumed"), let session = chat.transcript.session.id {
                await end(chat)
                if let again = await begin(resume: session) {
                    let after = await turn(again, ["open \(at("later"))"], answers: [.always])
                    say("resumed", after.last.contains("Page later") && again.url.hasSuffix("/later"), "\(after.said.prefix(200)) asked \(after.asked.count)")
                    await end(again)
                }
            } else { await end(chat) }
            if wants("blocked"), let fenced = await begin(blocked: true) {
                let inside = await turn(fenced, ["open \(at("inside"))", "shot"], answers: [.always])
                say("blocked", fenced.url.hasSuffix("/inside") && inside.image, "\(inside.steps.joined(separator: "; ")) \(inside.said.prefix(200))")
                await end(fenced)
            }
            if wants("unasked"), let free = await begin(unasked: true) {
                let quiet = await turn(free, whole)
                say("unasked", quiet.done && quiet.asked.isEmpty, "asked \(quiet.asked.count) \(quiet.asked.first ?? "") \(quiet.done ? "" : quiet.said)")
                await end(free)
            }
        } else { say("use", false, first.said); await end(chat) }
        control?.stop()
        print("LIVE \(harness) done, \(failed) of \(count) not ok")
        return failed == 0
    }
}
