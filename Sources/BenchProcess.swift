import Foundation
import Darwin
import Synchronization

/// The time a run is measured by: the Mac's time awake. A Mac sleeps when its lid is closed, and nothing works on then,
/// neither the harness nor the engine: that time is no run's. Checks give a clock of their own.
struct BenchClock: Sendable {
    /// A moment, as the time since some fixed one.
    var now: @Sendable () -> Duration
    /// Seconds since a moment.
    func seconds(since began: Duration) -> Double { BenchRunner.seconds(now() - began) }
    static let awake = BenchClock { .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))) }
}

/// Starting and ending the benchmark's programs: a harness, a verifier, git, the sandbox's self-test. Each runs in
/// a session of its own, so that it has no terminal to ask anything on and everything it starts can be found and
/// ended with it. Only the descriptors named here are passed on: nothing the app has open reaches a harness.
///
/// Each also starts with a mark of its own, which whatever it starts inherits (see `ProcessMark`): an entry of its
/// environment, `SHELLSTAR_BENCH_RUN`, and descriptor `markDescriptor`, open on a file that the app made for that
/// program and removed at once. A process that forked twice and began a session of its own, as a daemon does, has
/// left the program's tree, group and session, and is found by the mark alone.
enum BenchProcess {
    /// How a program ended.
    struct Ending: Equatable, Sendable {
        /// The exit status, or 128 + the signal that ended it, as a shell says it.
        var status: Int32
        /// It ran past its time and was ended.
        var timedOut = false
        /// It was ended because the run was stopped.
        var stopped = false
        /// It was ended because it went on after its run had made its limit of requests to the model.
        var spent = false
        /// The moment it was over, by the clock it was waited for with: it had ended, or it was to be ended. What it left
        /// behind is cleaned up after that, which is no time of the program's.
        var at: Duration?
    }

    /// A program that has been started. `entry` is its process as the kernel listed it then, which tells it from a
    /// later process with the same number.
    struct Started: Sendable {
        let pid: pid_t
        let entry: ProcessEntry?
        var mark: ProcessMark? = nil
    }
    /// The variable of the mark. Its value is new for each program, so that no mark is another run's.
    static let markVariable = "SHELLSTAR_BENCH_RUN"
    /// The descriptor of the mark's file in the program. High, so that a script's own `exec 9>…` leaves it be.
    static let markDescriptor: Int32 = 99

    enum Fault: LocalizedError {
        case spawn(String, Int32)
        var errorDescription: String? {
            switch self {
            case .spawn(let program, let code): "Can't start \((program as NSString).lastPathComponent): \(String(cString: strerror(code)))."
            }
        }
    }

    /// The descriptor a verifier's channel has in the program (see `run`).
    static let channelDescriptor: Int32 = 3

    /// Starts a program with standard input from /dev/null and its output to the descriptors given, which stay
    /// the caller's to close, and `channel`, when given, as `channelDescriptor`. Nothing else of the app's is
    /// inherited, and every signal is as a new program has it. `ready` is told of it before it runs its first line.
    static func spawn(_ command: [String], environment: [String: String], directory: String,
                      output: Int32, errors: Int32, channel: Int32? = nil, ready: ((Started) -> Void)? = nil) throws -> Started {
        guard let program = command.first, program.hasPrefix("/") else { throw Fault.spawn(command.first ?? "", ENOENT) }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                     | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
                                                     | (ready == nil ? 0 : POSIX_SPAWN_START_SUSPENDED)))
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, output, 1)
        posix_spawn_file_actions_adddup2(&actions, errors, 2)
        if let channel { posix_spawn_file_actions_adddup2(&actions, channel, channelDescriptor) }
        posix_spawn_file_actions_addchdir(&actions, directory)
        // The mark's file: the app's own descriptor closes on exec, so that nothing else it starts inherits it, and
        // the program gets its copy as `markDescriptor`.
        var template = Array((fm.temporaryDirectory.path + "/Shellstar-Bench-XXXXXX").utf8CString)
        let file = mkostemp(&template, O_CLOEXEC)
        guard file >= 0 else { throw Fault.spawn(program, errno) }
        unlink(template)
        var info = stat()
        guard fstat(file, &info) == 0 else { close(file); throw Fault.spawn(program, errno) }
        posix_spawn_file_actions_adddup2(&actions, file, markDescriptor)
        var environment = environment
        environment[markVariable] = UUID().uuidString
        let mark = ProcessMark(entry: markVariable + "=" + (environment[markVariable] ?? ""),
                               file: .init(device: UInt32(bitPattern: info.st_dev), inode: info.st_ino), since: ProcessMark.now())
        let arguments = command.map { strdup($0) } + [nil]
        let values = ChatEnvironment.list(environment).map { strdup($0) } + [nil]
        defer { (arguments + values).forEach { free($0) } }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, program, &actions, &attributes, arguments, values)
        guard code == 0 else { close(file); throw Fault.spawn(program, code) }
        running.withLock { _ = $0.insert(pid) }
        // Kept open until what carries the mark has ended: while it is, no other file has its inode.
        self.marks.withLock { $0[mark] = file }
        let started = Started(pid: pid, entry: ProcessTree.entry(pid), mark: mark)
        if let ready {
            ready(started)
            kill(pid, SIGCONT)
        }
        return started
    }

    /// The sessions the benchmark has started and not yet seen end.
    private static let running = Mutex<Set<pid_t>>([])
    /// The marks of the programs whose processes may still run, from the start until what they left has been ended,
    /// with the app's own descriptor of each mark's file.
    private static let marks = Mutex<[ProcessMark: Int32]>([:])
    /// Ends every one at once, for an app that quits: a harness must not work on with nobody to watch it. What
    /// carries their marks is asked to end, and ended a moment later.
    static func endAll() {
        for pid in running.withLock({ $0 }) {
            kill(-pid, SIGKILL)
            kill(pid, SIGKILL)
        }
        let marks = Set(self.marks.withLock { $0.keys })
        var known = ProcessTree.carrying(marks, in: ProcessTree.table())
        guard !known.isEmpty else { return }
        signal(known, SIGTERM)
        for _ in 0 ..< 10 {
            usleep(30_000)
            known = known.filter(ProcessTree.alive)
            if known.isEmpty { return }
        }
        for _ in 0 ..< 3 {
            known = ProcessTree.carrying(marks, in: ProcessTree.table())
            if known.isEmpty { return }
            signal(known, SIGKILL)
            usleep(20_000)
        }
    }

    /// Ends what carries a program's mark: asks it to end, and after `grace` ends it. A process that forks in the
    /// meantime passes the mark on, so the look is taken again until none is left.
    @concurrent static func end(marked mark: ProcessMark?, grace: Duration = .seconds(1)) async {
        guard let mark else { return }
        let marks: Set = [mark]
        var known = ProcessTree.carrying(marks, in: ProcessTree.table())
        guard !known.isEmpty else { return }
        signal(known, SIGCONT)
        signal(known, SIGTERM)
        let clock = ContinuousClock(), began = clock.now
        while clock.now - began < grace {
            try? await Task.sleep(for: .milliseconds(40))
            let fresh = ProcessTree.carrying(marks, in: ProcessTree.table()).filter { !known.contains($0) }
            signal(fresh, SIGTERM)
            known = (known + fresh).filter(ProcessTree.alive)
            if known.isEmpty { return }
        }
        for _ in 0 ..< 5 {
            known = ProcessTree.carrying(marks, in: ProcessTree.table())
            if known.isEmpty { return }
            signal(known, SIGKILL)
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
    /// The start time was read a moment ago, so the number still stands for the same process.
    private static func signal(_ entries: [ProcessEntry], _ value: Int32) {
        for entry in entries where ProcessTree.alive(entry) { kill(entry.pid, value) }
    }

    /// Waits for a program to end, at most `limit`, and ends it and everything it started when the time is up, when
    /// `stop` says so, or when `spent` does: the run has made its limit of requests to the model and the program went
    /// on. Whatever it left behind is ended too: a dev server an agent started must not outlive its run, nor one that
    /// went off on its own, which carries the program's mark.
    ///
    /// The limit is of time awake, by `clock`: a Mac that slept with its lid closed goes on where it was.
    @concurrent static func wait(_ started: Started, limit: Duration, clock: BenchClock = .awake,
                                 stop: @escaping @Sendable () -> Bool = { false },
                                 tick: @escaping @Sendable () async -> Void = {},
                                 spent: @escaping @Sendable () -> Bool = { false }) async -> Ending {
        let began = clock.now()
        var status: Int32 = 0, ending: Ending?
        var lastTick = began
        while ending == nil {
            let done = waitpid(started.pid, &status, WNOHANG)
            if done == started.pid {
                ending = Ending(status: decode(status), at: clock.now())
                break
            }
            if done < 0 && errno != EINTR {
                ending = Ending(status: -1, at: clock.now())
                break
            }
            let now = clock.now(), over = now - began >= limit, stopped = stop(), used = !over && !stopped && spent()
            if over || stopped || used {
                if let entry = started.entry { await ProcessTree.end(.init(leaders: [entry])) } else { kill(started.pid, SIGKILL) }
                // The leader has gone by now. It is collected here, so that its number is free again.
                _ = waitpid(started.pid, &status, 0)
                ending = Ending(status: decode(status), timedOut: over && !stopped, stopped: stopped, spent: used, at: now)
                break
            }
            if clock.now() - lastTick >= .milliseconds(450) {
                lastTick = clock.now()
                await tick()
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        // Collected, so its number may go to another process: a quit no longer ends its group.
        running.withLock { _ = $0.remove(started.pid) }
        if let entry = started.entry {
            let left = ProcessTree.left(by: entry, in: ProcessTree.table())
            if !left.isEmpty { await ProcessTree.end(.init(leftovers: left), grace: .seconds(1)) }
        }
        await end(marked: started.mark)
        // Only now: an app that quits meanwhile still ends what carries the mark.
        if let mark = started.mark, let file = marks.withLock({ $0.removeValue(forKey: mark) }) { close(file) }
        return ending ?? Ending(status: -1)
    }

    static func decode(_ status: Int32) -> Int32 {
        // The macros of <sys/wait.h> are not in Swift. The low seven bits are the signal; none means an exit.
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }

    /// Runs a short command to its end, its output to a file rather than a pipe: a program it leaves behind could
    /// keep a pipe open for ever. Its output, or nil when it could not run, ran past `patience` or failed.
    @concurrent static func output(_ command: [String], environment: [String: String], directory: String = "/",
                                   patience: Duration = .seconds(10)) async -> String? {
        guard let result = await run(command, environment: environment, directory: directory, patience: patience),
              result.ending.status == 0, !result.ending.timedOut else { return nil }
        return result.output
    }

    /// The same, with how it ended and what it said on standard error. Nil when it could not start.
    ///
    /// With `channel`, the program also gets a channel as `channelDescriptor`, a file of its own that has no name
    /// from before it starts, so that only what inherits the descriptor can write to it, and `channel` is what was
    /// written there; else nil. A verifier's test runner says its verdict there, and keeps the descriptor from the
    /// code it tests.
    @concurrent static func run(_ command: [String], environment: [String: String], directory: String = "/",
                                patience: Duration = .seconds(10), limit: Int = 1 << 20,
                                channel: Bool = false) async -> (ending: Ending, output: String, errors: String, channel: String?)? {
        let base = fm.temporaryDirectory.appendingPathComponent("Shellstar-bench-\(UUID().uuidString)")
        let out = open(base.path + ".out", O_CREAT | O_RDWR | O_TRUNC | O_CLOEXEC, 0o600)
        let err = open(base.path + ".err", O_CREAT | O_RDWR | O_TRUNC | O_CLOEXEC, 0o600)
        let said = channel ? open(base.path + ".said", O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC, 0o600) : -1
        unlink(base.path + ".said")
        defer {
            if out >= 0 { close(out) }
            if err >= 0 { close(err) }
            if said >= 0 { close(said) }
            unlink(base.path + ".out")
            unlink(base.path + ".err")
        }
        guard out >= 0, err >= 0, !channel || said >= 0,
              let started = try? spawn(command, environment: environment, directory: directory, output: out, errors: err,
                                       channel: channel ? said : nil) else { return nil }
        let ending = await wait(started, limit: patience)
        func read(_ path: String) -> String {
            guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
            defer { try? handle.close() }
            return String(decoding: (try? handle.read(upToCount: limit)) ?? Data(), as: UTF8.self)
        }
        var text: String?
        if channel {
            var bytes = [UInt8](repeating: 0, count: limit), count = 0
            while count < limit {
                let got = bytes.withUnsafeMutableBytes { pread(said, $0.baseAddress! + count, limit - count, off_t(count)) }
                if got <= 0 { break }
                count += got
            }
            text = String(decoding: bytes[..<count], as: UTF8.self)
        }
        return (ending, read(base.path + ".out"), read(base.path + ".err"), text)
    }

    // MARK: Memory

    /// The memory one process takes, as Activity Monitor's Memory column counts it. Nil for one that has gone or
    /// belongs to someone else.
    static func footprint(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }
    /// What a program and everything it started take together.
    static func footprint(of started: Started) -> UInt64 {
        let table = ProcessTree.table()
        return ProcessTree.members(of: started.pid, in: table).reduce(0) { $0 + (footprint($1.pid) ?? 0) }
    }
    /// The swap in use, in bytes. Nil when the system does not say.
    static func swap() -> UInt64? {
        var usage = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return usage.xsu_used
    }
}
