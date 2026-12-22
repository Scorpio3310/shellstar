import Foundation
import Synchronization

/// One process as the kernel lists it. The start time tells it from a later process with the same number.
struct ProcessEntry: Hashable, Sendable {
    let pid: pid_t
    let parent: pid_t
    let group: pid_t
    let started: Int64
    let zombie: Bool
    /// The account it runs as.
    let user: uid_t

    fileprivate init(_ info: kinfo_proc) {
        pid = info.kp_proc.p_pid
        parent = info.kp_eproc.e_ppid
        group = info.kp_eproc.e_pgid
        started = Int64(info.kp_proc.p_starttime.tv_sec) * 1_000_000 + Int64(info.kp_proc.p_starttime.tv_usec)
        zombie = info.kp_proc.p_stat == SZOMB
        user = info.kp_eproc.e_ucred.cr_uid
    }
    init(pid: pid_t, parent: pid_t, group: pid_t, started: Int64 = 0, zombie: Bool = false, user: uid_t = getuid()) {
        self.pid = pid; self.parent = parent; self.group = group; self.started = started; self.zombie = zombie; self.user = user
    }
    /// The same process, whatever has become of it since.
    static func == (a: ProcessEntry, b: ProcessEntry) -> Bool { a.pid == b.pid && a.started == b.started }
    func hash(into hasher: inout Hasher) { hasher.combine(pid); hasher.combine(started) }
}

/// A mark that a program passes on to everything it starts, so that a process that left its tree, its group and its
/// session can still be found: an entry of its environment, and a descriptor open on a file that only it has.
/// Neither is sure on its own. The kernel shows the environment of another program of the same account only when
/// that program is not part of macOS: on macOS 27 it shows none of `/bin/sh`'s, `/bin/sleep`'s or `perl`'s. And a
/// program may close the descriptors it was given, as Python's `subprocess` does for what it starts. A process that
/// does both, or starts a program with an environment of its own and without the descriptor, is not found.
struct ProcessMark: Hashable, Sendable {
    /// A file by its device and inode, which no other file has while it is open.
    struct File: Hashable, Sendable {
        let device: UInt32
        let inode: UInt64
    }
    /// The whole `NAME=value` entry of the environment.
    let entry: String
    let file: File
    /// When it was made, as `ProcessEntry.started` counts: what carries it was started since, so the search passes over
    /// every older process. Asking them all took 2 seconds on a Mac whose virtual machines held 275,000 files open, as each
    /// open file is looked at. 0 asks all.
    var since: Int64 = 0
    /// A minute before now: the clock may be set back a little between a mark and what carries it.
    static func now() -> Int64 { Int64((Date().timeIntervalSince1970 - 60) * 1_000_000) }
}

/// Finds and ends everything a chat started. SwiftTerm ends one process, the shell. The launcher
/// script, the tool and whatever the tool started are separate processes, and none may outlive the app.
enum ProcessTree {
    /// `room`: for the processes that start between the two calls. On a busy Mac a build can start more than that before this
    /// thread goes on, and macOS then gives no list at all. An empty one would say that a chat has no programs, and nothing of
    /// it would be ended, so it is asked again with more room.
    static func read(_ name: [Int32], room: Int = 64) -> [ProcessEntry] {
        var name = name, room = room
        let stride = MemoryLayout<kinfo_proc>.stride
        for _ in 0 ..< 12 {
            var size = 0
            guard sysctl(&name, UInt32(name.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
            var list = [kinfo_proc](repeating: kinfo_proc(), count: max(size / stride + room, 1))
            size = list.count * stride
            if sysctl(&name, UInt32(name.count), &list, &size, nil, 0) == 0 { return list.prefix(size / stride).map(ProcessEntry.init) }
            guard errno == ENOMEM else { return [] }
            room = max(room, 64) * 2
        }
        return []
    }
    static func table() -> [ProcessEntry] { read([CTL_KERN, KERN_PROC, KERN_PROC_ALL]) }
    /// The files a process has open, by their paths as the system resolves them. Empty for a process
    /// that has gone or belongs to someone else. Only the names are asked for: nothing is read from a file.
    static func files(of pid: pid_t) -> [String] {
        guard pid > 1 else { return [] }
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        // A process can open more between the two calls, so there is room for some more.
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 32)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        guard filled > 0 else { return [] }
        var paths: [String] = []
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        for item in list.prefix(Int(filled) / stride) where item.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            guard proc_pidfdinfo(pid, item.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if path.hasPrefix("/") { paths.append(path) }
        }
        return paths
    }
    /// The named pipes a process has open. Their kind is asked first, for all it has open, as a path costs far more.
    static func pipes(of pid: pid_t) -> [String] {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride, size = Int32(MemoryLayout<vnode_fdinfo>.size), whole = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 32)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        guard filled > 0 else { return [] }
        return list.prefix(Int(filled) / stride).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) }.compactMap { item in
            var kind = vnode_fdinfo(), info = vnode_fdinfowithpath()
            guard proc_pidfdinfo(pid, item.proc_fd, PROC_PIDFDVNODEINFO, &kind, size) == size, kind.pvi.vi_stat.vst_mode & S_IFMT == S_IFIFO,
                  proc_pidfdinfo(pid, item.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, whole) == whole else { return nil }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return path.hasPrefix("/") ? path : nil
        }
    }
    /// The folder a process works in. Nil for one that has gone or belongs to someone else.
    static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.hasPrefix("/") ? path : nil
    }
    static func entry(_ pid: pid_t) -> ProcessEntry? {
        guard pid > 1 else { return nil }
        return read([CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]).first { $0.pid == pid }
    }
    /// The environment a process was started with, as `NAME=value` entries: what the kernel keeps from its start,
    /// whatever it set or unset since. Empty for one that has gone or belongs to someone else.
    static func environment(of pid: pid_t) -> [String] {
        var buffer: [UInt8] = []
        return environment(of: pid, buffer: &buffer)
    }
    /// The same with a buffer that one look at many processes makes once.
    private static func environment(of pid: pid_t, buffer: inout [UInt8]) -> [String] {
        started(pid, buffer: &buffer)?.environment ?? []
    }
    /// The words a process was started with, its program's first, as the kernel keeps them: whatever the program
    /// changed of them since. Empty for one that has gone, belongs to someone else, or whose words macOS does not
    /// show, as it does not show those of a program that is part of macOS.
    static func arguments(of pid: pid_t) -> [String] {
        var buffer: [UInt8] = []
        return started(pid, buffer: &buffer)?.arguments ?? []
    }
    /// Its words and its environment in one look. Nil when the kernel does not say: the process has gone, belongs to someone
    /// else, or could not be read just then.
    static func told(_ pid: pid_t) -> (arguments: [String], environment: [String])? {
        #if TESTING
        if silent.withLock({ $0.contains(pid) }) { return nil }
        #endif
        return toldRoom.withLock { started(pid, buffer: &$0) }
    }
    /// A megabyte, made once: a build's programs are asked thousands of times.
    private static let toldRoom = Mutex<[UInt8]>([])
    #if TESTING
    /// Of these macOS says nothing.
    static let silent = Mutex<Set<pid_t>>([])
    #endif
    /// The program a process runs, as the kernel has it: the file, whatever its words call it. Nil for one that has gone.
    static func executable(of pid: pid_t) -> String? {
        guard pid > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    /// What KERN_PROCARGS2 holds of a process. Nil when the kernel does not say.
    private static func started(_ pid: pid_t, buffer: inout [UInt8]) -> (arguments: [String], environment: [String])? {
        guard pid > 1 else { return nil }
        if buffer.isEmpty {
            var most: Int32 = 0, size = MemoryLayout<Int32>.size
            var name = [CTL_KERN, KERN_ARGMAX]
            guard sysctl(&name, 2, &most, &size, nil, 0) == 0, most > 0 else { return nil }
            buffer = [UInt8](repeating: 0, count: Int(most))
        }
        var size = buffer.count
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return arguments(Array(buffer.prefix(size)))
    }
    /// What KERN_PROCARGS2 holds: the number of arguments, the path the program was started from, padding, the
    /// arguments and then the environment, each ending in a zero byte, and after the environment an empty string
    /// or the end. Nothing for bytes that are not that.
    static func arguments(_ bytes: [UInt8]) -> (arguments: [String], environment: [String]) {
        guard bytes.count >= 4 else { return ([], []) }
        let count = Int(Int32(littleEndian: bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }))
        guard count >= 0 else { return ([], []) }
        var index = 4
        // The path, then the zero bytes that pad it.
        while index < bytes.count && bytes[index] != 0 { index += 1 }
        while index < bytes.count && bytes[index] == 0 { index += 1 }
        func next() -> String? {
            guard index < bytes.count else { return nil }
            let start = index
            while index < bytes.count && bytes[index] != 0 { index += 1 }
            // A string that runs off the end was cut short: it is not taken.
            guard index < bytes.count else { return nil }
            defer { index += 1 }
            return String(decoding: bytes[start ..< index], as: UTF8.self)
        }
        var arguments: [String] = [], environment: [String] = []
        while arguments.count < count, let word = next() { arguments.append(word) }
        guard arguments.count == count else { return (arguments, []) }
        while let entry = next(), !entry.isEmpty { environment.append(entry) }
        return (arguments, environment)
    }
    /// The files a process has open, by device and inode. Empty for a process that has gone or belongs to someone
    /// else; a file of a program that is part of macOS is shown all the same.
    static func identities(of pid: pid_t) -> Set<ProcessMark.File> {
        guard pid > 1 else { return [] }
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 32)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        guard filled > 0 else { return [] }
        var found: Set<ProcessMark.File> = []
        let size = Int32(MemoryLayout<vnode_fdinfo>.size)
        for item in list.prefix(Int(filled) / stride) where item.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfo()
            guard proc_pidfdinfo(pid, item.proc_fd, PROC_PIDFDVNODEINFO, &info, size) == size else { continue }
            found.insert(ProcessMark.File(device: info.pvi.vi_stat.vst_dev, inode: info.pvi.vi_stat.vst_ino))
        }
        return found
    }
    /// This account's processes that carry one of `marks`: its entry, whole, in the environment they were started
    /// with, or its file open. Never this app, and never one that has gone. Either part may be missing from a process
    /// that carries the mark (see `ProcessMark`), so either is enough.
    static func carrying(_ marks: Set<ProcessMark>, in table: [ProcessEntry]) -> [ProcessEntry] {
        guard !marks.isEmpty else { return [] }
        let entries = Set(marks.map(\.entry)), files = Set(marks.map(\.file)), since = marks.map(\.since).min() ?? 0
        let own = getpid(), user = getuid()
        var buffer: [UInt8] = []
        return table.filter { entry in
            guard entry.pid > 1, entry.pid != own, entry.user == user, !entry.zombie, entry.started >= since else { return false }
            return environment(of: entry.pid, buffer: &buffer).contains(where: entries.contains)
                || !identities(of: entry.pid).isDisjoint(with: files)
        }
    }
    /// Whether this very process still runs. One that has exited and waits to be collected does not.
    static func alive(_ entry: ProcessEntry) -> Bool {
        guard let now = ProcessTree.entry(entry.pid) else { return false }
        return now.started == entry.started && !now.zombie
    }
    /// What belongs to the chat whose shell is `leader`: its process group, its session (job control
    /// puts background work into groups of its own), and everything any of those started.
    /// A process that left the session and whose parent has gone is not among them: see `ProcessKin`.
    static func members(of leader: pid_t, in table: [ProcessEntry],
                        session: (pid_t) -> pid_t = { getsid($0) }) -> [ProcessEntry] {
        guard leader > 1 else { return [] }
        var found = Set(table.filter { $0.pid == leader || $0.group == leader || session($0.pid) == leader }.map(\.pid))
        return descendants(of: &found, in: table)
    }
    /// What a shell that has gone left behind. Its group and its session still carry its number.
    /// Once that number belongs to a later process they are that one's, and nothing is taken.
    static func left(by leader: ProcessEntry, in table: [ProcessEntry],
                     session: (pid_t) -> pid_t = { getsid($0) }) -> [ProcessEntry] {
        guard !table.contains(where: { $0.pid == leader.pid && $0.started != leader.started }) else { return [] }
        return members(of: leader.pid, in: table, session: session)
    }
    /// The given processes, as far as they still run, and everything they started.
    static func survivors(of entries: [ProcessEntry], in table: [ProcessEntry]) -> [ProcessEntry] {
        let known = Set(table)
        var found = Set(entries.filter(known.contains).map(\.pid))
        return descendants(of: &found, in: table)
    }
    private static func descendants(of found: inout Set<pid_t>, in table: [ProcessEntry]) -> [ProcessEntry] {
        var grew = true
        while grew {
            grew = false
            for entry in table where found.contains(entry.parent) && found.insert(entry.pid).inserted { grew = true }
        }
        // Never this app, and never launchd or the kernel.
        let own = getpid()
        return table.filter { found.contains($0.pid) && $0.pid > 1 && $0.pid != own && !$0.zombie }
    }

    /// What `end` is asked to end: chats whose shell still runs, and what earlier chats left behind.
    struct Targets: Sendable {
        var leaders: [ProcessEntry] = []
        var leftovers: [ProcessEntry] = []
        var isEmpty: Bool { leaders.isEmpty && leftovers.isEmpty }
    }
    /// What to end for a shell that was running when last heard of. One that has ended and been collected
    /// since, with the word of it still on its way, no longer stands for its group and session in `end`.
    /// For that moment its number still names them, so what they hold is taken as what it left behind.
    static func targets(for leader: ProcessEntry) -> Targets {
        let table = table()
        return table.contains(leader) ? Targets(leaders: [leader]) : Targets(leftovers: left(by: leader, in: table))
    }
    /// `known`: what an earlier look found. Whatever those have started since belongs to the chat as well,
    /// also when the shell that named their group has gone in between. `engines`: those that were left out, and stay so, as
    /// nothing tells any more what they are once their starter has ended. Nil takes them too.
    private static func collect(_ targets: Targets, with known: [ProcessEntry] = [], leaving engines: inout Set<ProcessEntry>?) -> [ProcessEntry] {
        let table = table()
        var result: [ProcessEntry] = []
        // A group and a session are named after the shell. While the shell is listed, even as one that
        // has exited, its number cannot go to another process, so the name is safe to search by.
        for leader in targets.leaders where table.contains(leader) { result += members(of: leader.pid, in: table) }
        result += survivors(of: targets.leftovers + known, in: table)
        var seen = Set<pid_t>()
        result = result.filter { seen.insert($0.pid).inserted }
        guard let left = engines else { return result }
        let now = ProcessKin.engines(among: result.filter { !targets.leaders.contains($0) }, with: left), old = Set(known)
        engines = left.union(now.engines)
        // One that may be an engine waits for a look that says so.
        return result.filter { !now.engines.contains($0) && !left.contains($0) && (!now.unsaid.contains($0) || old.contains($0)) }
    }
    private static func signal(_ entries: [ProcessEntry], _ signal: Int32) {
        // The start time was read a moment ago, so the number still stands for the same process.
        for entry in entries where alive(entry) { kill(entry.pid, signal) }
    }
    /// Tells everything of a chat's to go on, as a shell's `fg` does after Ctrl+Z.
    @concurrent static func goOn(_ leader: ProcessEntry) async {
        var all: Set<ProcessEntry>?
        signal(collect(Targets(leaders: [leader]), leaving: &all), SIGCONT)
    }
    /// Asks everything to end as a closing terminal does, then asks again, and after `grace` no longer asks.
    /// Returns what is still running, which is nothing unless the kernel refuses. An engine that the chat's launcher has just
    /// started runs on: other chats' models run in it. `engines`: it goes too, by the person's own word.
    @concurrent @discardableResult
    static func end(_ targets: Targets, grace: Duration = .seconds(2), engines: Bool = false) async -> [ProcessEntry] {
        guard !targets.isEmpty else { return [] }
        let clock = ContinuousClock(), began = clock.now
        var left: Set<ProcessEntry>? = engines ? nil : []
        var known = collect(targets, leaving: &left)
        // A stopped process acts on a signal only once it continues.
        signal(known, SIGHUP)
        signal(known, SIGCONT)
        var asked = false
        while !known.isEmpty && clock.now - began < grace {
            try? await Task.sleep(for: .milliseconds(40))
            // What was found before still counts: a process whose parent just went is no longer in the tree.
            let fresh = collect(targets, with: known, leaving: &left)
            known = (known + fresh.filter { !known.contains($0) }).filter(alive)
            if !asked && clock.now - began >= grace / 2 {
                asked = true
                signal(known, SIGTERM)
            }
        }
        guard !known.isEmpty else { return [] }
        signal(known, SIGKILL)
        for _ in 0 ..< 50 where known.contains(where: alive) {
            try? await Task.sleep(for: .milliseconds(20))
            let fresh = collect(targets, with: known, leaving: &left).filter { !known.contains($0) }
            signal(fresh, SIGKILL)
            known += fresh
        }
        return known.filter(alive)
    }
}
