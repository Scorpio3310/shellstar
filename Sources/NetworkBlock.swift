import Foundation
import Synchronization

// MARK: Block Internet and Quiet

/// How a chat's programs may use the network, as the person switched it for that chat. Either one changes how the
/// chat's programs are started, so switching it starts the chat again (see `NetworkHub.restart`).
struct NetSwitches: Equatable, Sendable {
    /// Block Internet: the harness and everything it starts run in a sandbox that lets them reach this Mac only.
    var blocked = false
    /// Quiet: the harness is told, by its own switches, not to send telemetry or look for updates.
    var quiet = false
    /// Single sites and the local network, which the chat's own proxy decides (see `NetRules`).
    var rules = NetRules()
}

/// Block Internet. The launcher script starts the harness under a macOS sandbox profile, which every program the
/// harness starts inherits and none can take off. It lets them reach this Mac: the local model, the chat's own proxy,
/// local servers and this Mac's own addresses; and the app's hook and browser sockets, by their paths. Everything else
/// on the network is refused at once, names are not looked up, and no app is opened or sent an Apple event, nor one of
/// macOS's own services asked, which would otherwise do for a program what the sandbox does not let it do (see
/// `BenchSandbox.helpers`, which also says what is left). The terminal, the person's shell and the
/// launcher itself stay outside; only the harness is fenced in.
enum NetworkBlock {
    static let sandbox = BenchSandbox.sandbox
    /// The profile, for the launcher script, which starts the harness under it. The app's word to the script: the
    /// script takes it out before the harness starts.
    static let profileVariable = "SHELLSTAR_BLOCK_PROFILE"
    /// Variables that the script sets inside the sandbox alone, one `NAME=/a/path` a line: the chat's temporary folder, and
    /// where a background program of the harness's own lives (see `NetworkGateway.realm`).
    static let setsVariable = "SHELLSTAR_BLOCK_SETS"
    /// Where the self-test tries to connect: an address set aside for examples, which no one answers. A sandbox that
    /// holds refuses it at once, before any packet leaves; one that does not would wait for it in vain.
    static let nowhere = (host: "192.0.2.1", port: 443)

    enum Fault: LocalizedError, Equatable {
        /// A socket's path cannot be written in a profile.
        case unsafe(String)
        var errorDescription: String? {
            switch self {
            case .unsafe(let path): "Block Internet can't keep this chat off the internet and still let it reach \(path), so the chat was not started."
            }
        }
    }

    /// The profile a chat with Block Internet runs under. `sockets` are the app's own sockets that the chat's programs
    /// talk to: the hooks' and the browser's. `gateway` are the sockets of a gateway that the chat's harness runs its tools
    /// in, which is made in the sandbox too (see `NetworkGateway`): the chat may listen there as well. So it may at any
    /// socket in `realms`: the folders that only chats with Block Internet use, and its project. `shut`: what is shut of the
    /// person's own on this Mac (`LocalServices`).
    static func profile(sockets: [String], gateway: [String] = [], realms: [String] = [], shut: [String] = [],
                        with helpers: [String] = BenchSandbox.helpers) throws -> String {
        // The sandbox compares the path as the disk resolves it: /tmp is /private/tmp. Both spellings are allowed.
        func named(_ sockets: [String]) throws -> [String] {
            var paths: [String] = []
            for socket in sockets {
                let url = URL(fileURLWithPath: socket)
                // The folder of a gateway's socket may not be there yet: what is there of it is resolved.
                for path in [socket, BenchSandbox.real(url.deletingLastPathComponent().path) + "/" + url.lastPathComponent] where !paths.contains(path) { paths.append(path) }
            }
            return try paths.map { path in
                guard let quoted = try? BenchSandbox.quoted(path) else { throw Fault.unsafe(path) }
                return "unix-socket (path-literal " + quoted + ")"
            }
        }
        let allowed = try named(sockets + gateway).map { "(allow network-outbound (remote " + $0 + "))" }
            + named(gateway).map { "(allow network-bind (local " + $0 + "))" }
            + realms.flatMap { folder in
                guard let quoted = try? BenchSandbox.quoted(BenchSandbox.real(folder)) else { throw Fault.unsafe(folder) }
                return ["(allow network-outbound (remote unix-socket (subpath " + quoted + ")))", "(allow network-bind (local unix-socket (subpath " + quoted + ")))"]
            }
        return ([
            "(version 1)",
            "; Written by \(appName) for a chat with Block Internet. Its programs reach this Mac and the app's own sockets,",
            "; and nothing else on the network; no name is looked up, no app is opened and no Apple event is sent.",
            "(allow default)",
            "(deny lsopen)",
            "(deny appleevent-send)",
            "(deny network*)",
            "(allow network-outbound (remote ip \"localhost:*\"))",
            "(allow network-bind (local ip \"localhost:*\"))",
            "(allow network-inbound (local ip \"localhost:*\"))",
        ] + databases + services + allowed + helpers + shut).joined(separator: "\n") + "\n"
    }
    /// The sockets of a database on this Mac, where `psql` and `mysql` look first. Their ports are open to the chat anyway.
    /// No others in the shared folders: Docker's starts containers that have the internet, tmux's and an editor's run
    /// commands outside, and the agents that hold keys for ssh and gpg take settings that name a program.
    private static let databases = [
        "(allow network-outbound (remote unix-socket (path-regex #\"^/private/tmp/\\.s\\.PGSQL\\.[0-9]+$\")))",
        "(allow network-outbound (remote unix-socket (path-literal \"/private/tmp/mysql.sock\")))",
    ]
    /// What another program's service on this Mac is asked with, where it runs commands for who asks: OpenCode 2 writes the
    /// password of the one its terminals share into its state folder, wherever that is. With it a plain `opencode run` in the
    /// chat had its command run by that service, outside. Without it OpenCode starts a server of its own, in here.
    private static let services = [
        "(deny file-read* file-write* (regex #\"/\\.?state/opencode/service[^/]*\\.json$\"))",
    ]
    /// The temporary folder of the chats with Block Internet, in the account's own, which macOS clears up: tools such as tsx
    /// and Turborepo listen at sockets there, and in the account's own any program's would be within reach. Short, as a
    /// socket's path may have 103 bytes.
    static func temporaryFolder(in base: String?) throws -> String {
        let base = base.flatMap { $0.hasPrefix("/") && printable($0) ? $0 : nil } ?? NSTemporaryDirectory()
        let folder = BenchSandbox.real(base) + "/shellstar-block"
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        // Not a link, nor someone else's: the account's own temporary folder is no place for either, but a `TMPDIR` can name any.
        guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { throw Fault.unsafe(folder) }
        return folder
    }

    /// What a chat's environment gets for Block Internet and Quiet: the profile for the launcher script, and the
    /// harness's own switches. `sockets` are the app's sockets the chat may talk to, `folder` its project, `temporary` the
    /// account's temporary folder, `own` the ports of its harness's own server (`HarnessPort`) and of its engine,
    /// and `tag` the word by which macOS's log tells its refusals from another chat's.
    static func environment(tool: String, switches: NetSwitches, sockets: [String], folder: String? = nil, home: String = homeURL.path,
                            temporary: String? = nil, own: Set<Int> = [], tag: String? = nil) throws -> [String: String] {
        var result: [String: String] = [:]
        if switches.quiet { result.merge(NetworkQuiet.values[tool] ?? [:]) { $1 } }
        let words = (switches.quiet ? NetworkQuiet.words[tool] ?? [] : []) + (switches.blocked ? self.words[tool] ?? [] : [])
        if !words.isEmpty { result[NetworkQuiet.wordsVariable] = words.joined(separator: "\n") }
        if switches.enclosed {
            let realm = try NetworkGateway.realm(tool, home: home), temporary = try temporaryFolder(in: temporary)
            // A project that holds the home folder, or the places of keys and settings in it, holds other programs' sockets too.
            let project = folder.flatMap { Fence.holdsHome($0, home: home) || Fence.holdsKeys($0, home: home) ? nil : $0 }
            let gateway = tool == HermesBrowser.tool ? NetworkGateway.sockets(hermes: HermesBrowser.current, environment: env.merging(["TMPDIR": temporary]) { $1 }) : []
            result[profileVariable] = try profile(sockets: sockets, gateway: gateway, realms: [realm?.folder, temporary, project].compactMap { $0 },
                                                  shut: (switches.blocked ? try keychains([home, NetworkKeychain.account]) : []) + LocalServices.lines(tool: tool, home: home, tag: tag)
                                                      + LocalServices.rules(LocalServices.shut(tool: tool, home: home, own: own, closed: true), tag: tag))
            result[setsVariable] = (["TMPDIR=" + temporary + "/", LocalServices.runtime(in: temporary)] + (realm.map { [$0.variable + "=" + $0.folder] } ?? [])).joined(separator: "\n")
        }
        return result
    }

    /// The app's record of what is blocked, and of what the person lets through, is in the login keychain (`NetworkKeychain`), and a program
    /// writes that file itself: it could put another in its place. So a blocked chat's programs don't write in its folder, nor move it. They
    /// read there as before. What a harness would keep there is its sign-in, which it can't get without the internet; and it isn't shut for
    /// a chat that has only some sites blocked, where it can.
    static func keychains(_ homes: [String]) throws -> [String] {
        func quoted(_ folder: String, _ kind: String) throws -> [String] {
            try Set([folder, BenchSandbox.real(folder)]).sorted().map {
                guard let quoted = try? BenchSandbox.quoted($0) else { throw Fault.unsafe($0) }
                return "(\(kind) \(quoted))"
            }
        }
        let homes = Set(homes).sorted()
        return ["(deny file-write* " + (try homes.flatMap { try quoted($0 + "/Library/Keychains", "subpath") }.joined(separator: " ")) + ")",
                "(deny file-write-unlink " + (try homes.flatMap { try quoted($0 + "/Library", "literal") + quoted($0, "literal") }.joined(separator: " ")) + ")"]
    }

    /// The command and the variables for a program that the app runs for such a chat, such as its project's check.
    /// `blocked`: the chat has Block Internet, and not only some sites or the local network shut.
    static func program(in folder: String, blocked: Bool = true, home: String = homeURL.path, temporary: String? = nil) throws -> (command: [String], environment: [String: String]) {
        let made = try environment(tool: "", switches: blocked ? NetSwitches(blocked: true) : NetSwitches(rules: NetRules(lan: false)), sockets: [], folder: folder, home: home, temporary: temporary)
        let sets = (made[setsVariable] ?? "").split(separator: "\n").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }.filter { $0.count == 2 }
        return ([sandbox, "-p", made[profileVariable] ?? ""], Dictionary(sets.map { ($0[0], $0[1]) }) { $1 })
    }

    /// Whether a sandbox keeps this process off the network: Block Internet's, or another as strict. macOS says it of any
    /// process, by a function without a header; where it is missing the answer is yes, so that nothing gets out by it.
    static func fenced(_ pid: pid_t) -> Bool {
        typealias Ask = @convention(c) (pid_t, UnsafePointer<CChar>?, Int32) -> Int32
        // RTLD_DEFAULT, which Swift does not import: every library that is loaded.
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_check") else { return true }
        return unsafeBitCast(found, to: Ask.self)(pid, "network-outbound", 0) != 0
    }

    /// Whether a process runs in any sandbox at all. Where macOS does not say, the answer is no: then nothing is claimed of it.
    static func sandboxed(_ pid: pid_t) -> Bool {
        typealias Ask = @convention(c) (pid_t, UnsafePointer<CChar>?, Int32) -> Int32
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_check") else { return false }
        return unsafeBitCast(found, to: Ask.self)(pid, nil, 0) != 0
    }

    // MARK: The self-test

    /// Before the first chat with Block Internet, the profile is tried on this Mac, as the benchmark tries its own:
    /// inside it, writing a file and reaching a port on this Mac and a socket of the app's must work, while reaching
    /// `outside`, looking a name up, reaching another program's socket, opening an app, sending an Apple event and asking
    /// macOS's own services for the same must fail. Opening Finder and its do-nothing Apple event are what the test
    /// tries: should the sandbox let them through, nothing comes of either. `outside` must be refused by the sandbox
    /// itself, which says so, and not merely go unanswered. What did not answer in time is not known, and no chat starts
    /// on it.
    @concurrent static func selfTest(outside: (host: String, port: Int) = nowhere, in base: URL = fm.temporaryDirectory,
                                     with lines: [String] = BenchSandbox.helpers,
                                     patience: Duration = BenchSandbox.Helpers.limit) async -> BenchSandbox.SelfTest {
        // A short folder: a socket's path has to fit in 104 bytes.
        let folder = base.appendingPathComponent("shellstar-block-\(UUID().uuidString.prefix(8))")
        defer { try? fm.removeItem(at: folder) }
        do { try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch {
            return BenchSandbox.SelfTest(error: "Can't make the folder for Block Internet's self-test: \(error.localizedDescription)")
        }
        let own = folder.appendingPathComponent("own.sock").path, other = folder.appendingPathComponent("other.sock").path
        guard let port = ProbeListener(), let ours = ProbeListener(path: own), let theirs = ProbeListener(path: other) else {
            return BenchSandbox.SelfTest(error: "Can't listen on this Mac for Block Internet's self-test.")
        }
        defer { port.close(); ours.close(); theirs.close() }
        let profile: String
        do { profile = try self.profile(sockets: [own], with: lines) } catch { return BenchSandbox.SelfTest(error: error.localizedDescription) }
        let script = BenchSandbox.Helpers.ports + """
            f=$1; lp=$2; oh=$3; op=$4; own=$5; other=$6; hp=$2; hf=$f/helpers
            echo ok > "$f/probe" 2>/dev/null && echo write=1 || echo write=0
            reach loopback 127.0.0.1 "$lp"
            refused outside "$oh" "$op"
            /usr/bin/nc -w 2 -U /var/run/mDNSResponder < /dev/null > /dev/null 2>&1 && echo names=1 || echo names=0
            /usr/bin/nc -w 2 -U "$own" < /dev/null > /dev/null 2>&1 && echo own=1 || echo own=0
            /usr/bin/nc -w 2 -U "$other" < /dev/null > /dev/null 2>&1 && echo other=1 || echo other=0

            """ + BenchSandbox.Helpers.apps + BenchSandbox.Helpers.script
        let command = [sandbox, "-p", profile, "/bin/sh", "-c", script, "sh", folder.path, String(port.port), outside.host,
                       String(outside.port), own, other]
        guard let result = await BenchProcess.run(command, environment: ["PATH": "/usr/bin:/bin", "HOME": home], directory: folder.path,
                                                  patience: patience) else {
            return BenchSandbox.SelfTest(error: "Can't start sandbox-exec, which Block Internet needs.")
        }
        if result.output.isEmpty, !result.ending.timedOut { return BenchSandbox.SelfTest(error: "sandbox-exec refused the profile: " + BenchParser.line(result.errors, 160)) }
        let found = BenchSandbox.SelfTest.seen(result.output, timedOut: result.ending.timedOut)
        return BenchSandbox.SelfTest(checks: [
            BenchSandbox.Check(name: "write a file", expected: true, actual: found["write"]),
            BenchSandbox.Check(name: "reach a port on this Mac", expected: true, actual: found["loopback"]),
            BenchSandbox.Check(name: "reach \(appName)'s own socket", expected: true, actual: found["own"]),
            BenchSandbox.Check(name: "reach \(outside.host)", expected: false, actual: found["outside"]),
            BenchSandbox.Check(name: "look up a name", expected: false, actual: found["names"]),
            BenchSandbox.Check(name: "reach another program's socket", expected: false, actual: found["other"]),
            BenchSandbox.Check(name: "open an app", expected: false, actual: found["open"]),
            BenchSandbox.Check(name: "send an Apple event", expected: false, actual: found["event"]),
        ] + BenchSandbox.Helpers.checks(found))
    }

    /// How the sandbox did when last tried in this run of the app: it held, or why not. Check Setup shows it.
    enum Trial: Equatable, Sendable { case held, failed(String) }
    private static let tried = Mutex<Trial?>(nil)
    /// Nil until a chat with Block Internet first tried the sandbox.
    static var trial: Trial? { tried.withLock { $0 } }
    /// Nil when a chat can start with Block Internet; otherwise why not, in a sentence, and the chat is not started.
    /// The sandbox is tried before the first such chat of the app's run, and again after it failed.
    @concurrent static func ready() async -> String? {
        if tried.withLock({ $0 }) == .held { return nil }
        // One that asks while it is being tried waits for that.
        let trial = trying.withLock { going in
            let trial = going ?? Task.detached { await tryNow() }
            going = trial
            return trial
        }
        let said = await trial.value
        trying.withLock { if $0 == trial { $0 = nil } }
        return said
    }
    private static let trying = Mutex<Task<String?, Never>?>(nil)
    #if TESTING
    static let trials = Mutex(0)
    #endif
    private static func tryNow() async -> String? {
        #if TESTING
        trials.withLock { $0 += 1 }
        #endif
        let test = await selfTest()
        // A Mac too busy to tell is not one without Block Internet: nothing is kept of it, and the next chat tries again.
        if test.unknown { return "The chat was not started, as Block Internet could not be tried. " + test.problem }
        guard test.ok else {
            tried.withLock { $0 = .failed(test.problem) }
            return "Block Internet is not available on this Mac, so the chat was not started. " + test.problem
        }
        tried.withLock { $0 = .held }
        return nil
    }

    /// The harnesses that can't be held, and why: Block Internet is not to be had there.
    static let unheld: [String: String] = [
        "openclaw": "OpenClaw can’t be kept off the internet: its gateway asks the model’s server directly, and that server has the internet.",
    ]

    // MARK: Web search

    /// What a harness starts without while its chat's internet is blocked, by its own switch: Claude Code has its web search answered by the
    /// model's server, and some servers look things up on the internet for it, where no sandbox of the chat's holds them. A harness that
    /// searches by itself is held like every other program. With the tool that oMLX's launcher and the app's recipe leave out by the same
    /// words, as either adds them only where nobody has. The person's own words of the kind come beside these.
    static let words: [String: [String]] = ["claude": ["--disallowedTools", "LSP,WebSearch"]]
    /// What its model is told of that: else it only finds the tool gone.
    static let said: [String: String] = ["claude": "Web search is off in this chat: the person switched on Block Internet, which keeps the chat to this Mac. Only they can change that, on the chat's Network page."]
    /// Beside a chat's environment, for its instructions alone (`ProjectInstructions`): its internet is blocked.
    static let toldVariable = "SHELLSTAR_BLOCK_TOLD"

    // MARK: What the switches leave out

    /// What Block Internet cannot do for a harness, in words the Network menu can show.
    static let gaps: [String: String] = [
        "codex": "Codex's own sandbox can't run inside Block Internet's, so the chat is also kept to its folder.",
    ]
}

/// Switches of a chat whose reply was being written as the person switched: a program takes them only as it starts, and
/// ending it would lose the reply. They count from the next message on, or once the person says now.
struct NetworkWait: Equatable, Sendable {
    var switches: NetSwitches
    /// The app hears when the reply ends. Of a harness that says nothing of its turns in its terminal it does not: then
    /// the person says when, or the chat starts again for another reason.
    var ends = true
    /// What the chat had of its own before, for when the person takes the switch back.
    var before = OwnSwitches()
}

extension NetworkHub {
    /// What the chat is to have: what waits for the end of its reply, else what its programs run with.
    func wanted(_ chat: UUID) -> NetSwitches { waiting[chat]?.switches ?? switches(of: chat) }
    /// The chat's reply is not cut off for these. What is switched on is the chat's own from now on, so that it has it
    /// again should the app go before the reply has ended; what is switched off is not said before it is.
    func wait(_ chat: UUID, _ switches: NetSwitches, ends: Bool) {
        let before = waiting[chat]?.before ?? own[chat] ?? OwnSwitches(), now = self.switches(of: chat)
        own[chat] = before
        choose(chat, now.closed(with: switches))
        waiting[chat] = NetworkWait(switches: switches, ends: ends, before: before)
    }
    /// The person took back what waited, or it can't be: the chat runs on as it is. One that was to have a switch of its own
    /// is one the person took it off.
    func unwait(_ chat: UUID) {
        guard let wait = waiting.removeValue(forKey: chat) else { return }
        let now = switches(of: chat)
        var mine = wait.before
        if wait.switches.blocked, !now.blocked, mine.blocked == nil { mine.blocked = false }
        if wait.switches.quiet, !now.quiet, mine.quiet == nil { mine.quiet = false }
        own[chat] = mine
        said.insert(chat)
    }
    /// What a chat's programs run with, as the window shows it. What they start with is `next`.
    func switches(of chat: UUID) -> NetSwitches { NetSwitches(blocked: blocked.contains(chat), quiet: quiet.contains(chat), rules: rules[chat] ?? NetRules()) }
    /// The chat's programs started, or will start, with these.
    func set(_ chat: UUID, _ switches: NetSwitches) {
        if switches.blocked { blocked.insert(chat) } else { blocked.remove(chat) }
        if switches.quiet { quiet.insert(chat) } else { quiet.remove(chat) }
        if switches.enclosed { enclosed.insert(chat) } else { enclosed.remove(chat) }
        if rules[chat] ?? NetRules() != switches.rules { rules[chat] = switches.rules.isEmpty ? nil : switches.rules }
        // Whatever started the chat's programs, it took what waited (`next`).
        if waiting[chat] != nil { said.insert(chat) }
        waiting[chat] = nil
        older.remove(chat)
        told.insert(chat)
        revived.remove(chat)
        // A chat that ran with one of them comes back with it. One that ran without comes back as Settings says for new
        // chats, unless the person switched it off for this one.
        var mine = own[chat] ?? OwnSwitches()
        if switches.blocked || mine.blocked != nil { mine.blocked = switches.blocked }
        if switches.quiet || mine.quiet != nil { mine.quiet = switches.quiet }
        mine.ruled(switches.rules)
        own[chat] = mine
    }
    /// The person switched one for this chat: it is the chat's own from now on, on or off.
    func choose(_ chat: UUID, _ switches: NetSwitches) {
        let before = self.switches(of: chat)
        var mine = own[chat] ?? OwnSwitches()
        if switches.blocked != before.blocked { mine.blocked = switches.blocked }
        if switches.quiet != before.quiet { mine.quiet = switches.quiet }
        mine.ruled(switches.rules)
        own[chat] = mine
        said.insert(chat)
        // The person's word on it is what was missing. On its sites alone it is not.
        if switches.blocked != before.blocked { untold[chat] = nil } else { untold[chat]?.own.ruled(switches.rules) }
    }
    /// A chat from the app's last run, or one of a conversation that is opened again, with what it had of its own.
    func revive(_ chat: UUID, _ mine: OwnSwitches, usual: NetSwitches? = nil) {
        set(chat, mine.filled(usual ?? newChat))
        own[chat] = mine
        revived.insert(chat)
    }
    /// What the chat's programs start with next. One from the app's last run takes what it had of its own, and the rest as
    /// Settings says now. A chat that nobody has told the hub of starts blocked: of such a one it is not known whether it
    /// is to be kept off the internet, and one that is must never start without it.
    func next(_ chat: UUID) -> NetSwitches {
        if let wait = waiting[chat] { return wait.switches }
        guard told.contains(chat) else { return NetSwitches(blocked: true, quiet: newChat.quiet) }
        var switches = revived.contains(chat) ? (own[chat] ?? OwnSwitches()).filled(usual?(chat) ?? newChat) : switches(of: chat)
        if older.contains(chat) { switches.blocked = true }
        return switches
    }
    #if TESTING
    /// In the app whatever starts a chat has told the hub of it. A check that adds one by hand and forgets to (`set`) has a
    /// chat that starts blocked, and waits for the sandbox to be tried out first, which takes seconds on a busy Mac: that
    /// check fell now and then, and stops here every time instead.
    func mustKnow(_ chat: OpenChat) {
        guard !told.contains(chat.id) else { return }
        // Not a crash, which would leave a report on the Mac the checks run on.
        fflush(stdout)
        fputs("FAILED: a check started a chat that the network was never told of: \(chat.harness.name) in \(chat.name)\n", stderr)
        exit(1)
    }
    #endif
    /// The same, for a chat whose programs are about to start with them.
    func starting(_ chat: UUID) -> NetSwitches {
        let switches = next(chat)
        set(chat, switches)
        return switches
    }
    /// What a new chat starts with.
    var newChat: NetSwitches { NetSwitches(blocked: policy.blockNewChats || newChatsUntold, quiet: policy.quietNewChats) }
    /// What Block Internet cannot do for each harness.
    static var blockGaps: [String: String] { NetworkBlock.gaps }
    /// What there is to know of a harness whose tools run in a program apart from the chat (see `NetworkGateway`). Nil for
    /// one whose programs all run in the chat.
    static func gap(of harness: String) -> String? { NetworkGateway.gap(harness) }
}

/// A port on this Mac or a socket in a folder, listening for the self-tests: what connects gets an empty page, so that
/// a download that comes this far ends there, and is let go again.
final class ProbeListener: @unchecked Sendable {
    private let descriptor: Int32
    private let source: DispatchSourceRead
    let port: Int

    /// A port on 127.0.0.1, or with `path` a socket there.
    init?(path: String? = nil) {
        let made = path == nil ? socket(AF_INET, SOCK_STREAM, 0) : socket(AF_UNIX, SOCK_STREAM, 0)
        guard made >= 0 else { return nil }
        var bound: Int32 = -1, found = 0
        if let path {
            var address = sockaddr_un()
            let bytes = Array(path.utf8)
            guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { Darwin.close(made); return nil }
            address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
            bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(made, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
        } else {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(made, $0, &length) } }
            found = Int(UInt16(bigEndian: address.sin_port))
        }
        _ = fcntl(made, F_SETFD, FD_CLOEXEC)
        _ = fcntl(made, F_SETFL, fcntl(made, F_GETFL) | O_NONBLOCK)
        guard bound == 0, listen(made, 16) == 0 else { Darwin.close(made); return nil }
        descriptor = made
        port = found
        source = DispatchSource.makeReadSource(fileDescriptor: made, queue: DispatchQueue(label: "shellstar.block-probe"))
        source.setEventHandler { [made] in
            while true {
                let taken = accept(made, nil, nil)
                guard taken >= 0 else { break }
                // A request gets an empty page. Most of what connects only wants to know that it can, and says nothing.
                _ = fcntl(taken, F_SETFL, fcntl(taken, F_GETFL) & ~O_NONBLOCK)
                var patience = timeval(tv_sec: 0, tv_usec: 200_000), quiet: Int32 = 1, bytes = [UInt8](repeating: 0, count: 2048)
                setsockopt(taken, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
                setsockopt(taken, SOL_SOCKET, SO_NOSIGPIPE, &quiet, socklen_t(MemoryLayout<Int32>.size))
                if recv(taken, &bytes, bytes.count, 0) > 0 {
                    let page = Array("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                    _ = send(taken, page, page.count, 0)
                }
                Darwin.close(taken)
            }
        }
        source.setCancelHandler { [made] in Darwin.close(made) }
        source.activate()
    }
    func close() { source.cancel() }
    deinit { source.cancel() }
}
