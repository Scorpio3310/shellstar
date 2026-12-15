import Foundation
import Darwin
import Synchronization

/// Starting and ending the benchmark's programs: a harness, a verifier, git, the sandbox's self-test. Each runs in
/// a session of its own, so that it has no terminal to ask anything on and everything it starts can be found and
/// ended with it. Only the descriptors named here are passed on: nothing the app has open reaches a harness.
enum BenchProcess {
    /// How a program ended.
    struct Ending: Equatable, Sendable {
        /// The exit status, or 128 + the signal that ended it, as a shell says it.
        var status: Int32
        /// It ran past its time and was ended.
        var timedOut = false
        /// It was ended because the run was stopped.
        var stopped = false
    }

    /// A program that has been started. `entry` is its process as the kernel listed it then, which tells it from a
    /// later process with the same number.
    struct Started: Sendable {
        let pid: pid_t
        let entry: ProcessEntry?
    }

    enum Fault: LocalizedError {
        case spawn(String, Int32)
        var errorDescription: String? {
            switch self {
            case .spawn(let program, let code): "Can't start \((program as NSString).lastPathComponent): \(String(cString: strerror(code)))."
            }
        }
    }

    /// Starts a program with standard input from /dev/null and its output to the descriptors given, which stay
    /// the caller's to close. Nothing else of the app's is inherited, and every signal is as a new program has it.
    static func spawn(_ command: [String], environment: [String: String], directory: String,
                      output: Int32, errors: Int32) throws -> Started {
        guard let program = command.first, program.hasPrefix("/") else { throw Fault.spawn(command.first ?? "", ENOENT) }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                     | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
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
        posix_spawn_file_actions_addchdir(&actions, directory)
        let arguments = command.map { strdup($0) } + [nil]
        let values = ChatEnvironment.list(environment).map { strdup($0) } + [nil]
        defer { (arguments + values).forEach { free($0) } }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, program, &actions, &attributes, arguments, values)
        guard code == 0 else { throw Fault.spawn(program, code) }
        running.withLock { _ = $0.insert(pid) }
        return Started(pid: pid, entry: ProcessTree.entry(pid))
    }

    /// The sessions the benchmark has started and not yet seen end.
    private static let running = Mutex<Set<pid_t>>([])
    /// Ends every one at once, for an app that quits: a harness must not work on with nobody to watch it.
    static func endAll() {
        for pid in running.withLock({ $0 }) {
            kill(-pid, SIGKILL)
            kill(pid, SIGKILL)
        }
    }

    /// Waits for a program to end, at most `limit`, and ends it and everything it started when the time is up or
    /// `stop` says so. Whatever it left behind is ended too: a dev server an agent started must not outlive its run.
    @concurrent static func wait(_ started: Started, limit: Duration, stop: @escaping @Sendable () -> Bool = { false },
                                 tick: @escaping @Sendable () async -> Void = {}) async -> Ending {
        let clock = ContinuousClock(), began = clock.now
        var status: Int32 = 0, ending: Ending?
        var lastTick = began
        while ending == nil {
            let done = waitpid(started.pid, &status, WNOHANG)
            if done == started.pid {
                ending = Ending(status: decode(status))
                break
            }
            if done < 0 && errno != EINTR {
                ending = Ending(status: -1)
                break
            }
            let over = clock.now - began >= limit, stopped = stop()
            if over || stopped {
                if let entry = started.entry { await ProcessTree.end(.init(leaders: [entry])) } else { kill(started.pid, SIGKILL) }
                // The leader has gone by now. It is collected here, so that its number is free again.
                _ = waitpid(started.pid, &status, 0)
                ending = Ending(status: decode(status), timedOut: over && !stopped, stopped: stopped)
                break
            }
            if clock.now - lastTick >= .milliseconds(450) {
                lastTick = clock.now
                await tick()
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        running.withLock { _ = $0.remove(started.pid) }
        if let entry = started.entry {
            let left = ProcessTree.left(by: entry, in: ProcessTree.table())
            if !left.isEmpty { await ProcessTree.end(.init(leftovers: left), grace: .seconds(1)) }
        }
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
    @concurrent static func run(_ command: [String], environment: [String: String], directory: String = "/",
                                patience: Duration = .seconds(10), limit: Int = 1 << 20) async -> (ending: Ending, output: String, errors: String)? {
        let base = fm.temporaryDirectory.appendingPathComponent("Shellstar-bench-\(UUID().uuidString)")
        let out = open(base.path + ".out", O_CREAT | O_RDWR | O_TRUNC | O_CLOEXEC, 0o600)
        let err = open(base.path + ".err", O_CREAT | O_RDWR | O_TRUNC | O_CLOEXEC, 0o600)
        defer {
            if out >= 0 { close(out) }
            if err >= 0 { close(err) }
            unlink(base.path + ".out")
            unlink(base.path + ".err")
        }
        guard out >= 0, err >= 0,
              let started = try? spawn(command, environment: environment, directory: directory, output: out, errors: err) else { return nil }
        let ending = await wait(started, limit: patience)
        func read(_ path: String) -> String {
            guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
            defer { try? handle.close() }
            return String(decoding: (try? handle.read(upToCount: limit)) ?? Data(), as: UTF8.self)
        }
        return (ending, read(base.path + ".out"), read(base.path + ".err"))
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
