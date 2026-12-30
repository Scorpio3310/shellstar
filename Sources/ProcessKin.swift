import Darwin
import Foundation
import Synchronization

// What a chat started also runs on once its parent has gone: a server behind `nohup`, a loop that was disowned, a daemon that
// forks twice. It has left the chat's tree then, often its group and its session too, and macOS shows nobody the environment
// of its own programs, such as sh, curl and its python3. So the app remembers whose each program is while its parent lives:
// macOS tells of every fork of a program that is asked about (kqueue), and each child is asked about in turn.
//
// A child that was gone before the app looked can have left one behind that nobody saw. Under all this is a net: macOS holds
// the app responsible for whatever it or one of its programs started, through forks, new sessions and lost parents, and holds
// every program that launchd starts responsible for itself, as `open` has it start one. What is ours by that and known to no
// chat is "not clear": it is named, and never ended by itself.
//
// A chat starts through the person's shell, whose files start programs of their own: an SSH agent, a prompt's helper. Those are
// the person's, as in any window of Terminal, and none of them is a chat's here. macOS tells of the moment at which the shell
// becomes the app's launcher; what was started before it, with whatever that starts later, is the shell's.

/// A program of a chat's that is no longer in the chat's tree.
struct ProcessStray: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// The chat's own: a server, a loop, a build.
        case own
        /// It may hold somebody's work by now: an app, a terminal's server such as tmux, a virtual machine, or a model.
        case person
        /// A harness's background program, which the harness's other chats use: the harness's id.
        case shared(String)
        /// Nobody saw which chat started it, or the app that knew has been quit since.
        case unclear
    }
    var entry: ProcessEntry
    var kind: Kind
    static func == (a: Self, b: Self) -> Bool { a.entry == b.entry && a.kind == b.kind }
    func hash(into hasher: inout Hasher) { hasher.combine(entry) }
}

/// A chat's program as the app last knew of it, for the app's next run: its number and its start tell that it is the same.
struct ProcessLeft: Codable, Hashable, Sendable {
    var pid: Int32
    var started: Int64
    var folder: String
}

final class ProcessKin: Sendable {
    static let shared = ProcessKin()
    /// Whom macOS holds responsible for a program. The checks hand in their own.
    private let responsible: @Sendable (pid_t) -> pid_t?
    /// The ports a program listens at. Nil when macOS does not say.
    private let ports: @Sendable (pid_t) -> Set<Int>?
    init(responsible: @escaping @Sendable (pid_t) -> pid_t? = { ProcessKin.responsible($0) }, ports: @escaping @Sendable (pid_t) -> Set<Int>? = { NetSockets.listening($0) }) {
        self.responsible = responsible
        self.ports = ports
    }

    private struct Member {
        var entry: ProcessEntry
        /// The app's own child that it descends from. A chat's program is one of those until the chat is known.
        var root: pid_t
        /// Started below one that is not the chat's alone, and so no more the chat's than that one.
        var under: ProcessStray.Kind?
        /// When the program began that the start's own shell had started, and that this one descends from, or is.
        var top: Int64
    }
    private struct Family {
        var folder = ""
        var began: Int64 = .max
        /// The chat's shell, or its program on pipes, of each run in this row.
        var runs: [ProcessEntry] = []
        /// Those of them that are kept to the folder, and when each became the launcher, in microseconds as a start is told in.
        var kept: Set<ProcessEntry> = [], ready: [ProcessEntry: Int64] = [:]
        var members: [pid_t: Member] = [:]
        /// The groups and sessions of its programs, for one that nobody saw start. A number counts while any process has it.
        var groups: Set<pid_t> = []
        /// What its programs carry in their environment, where macOS shows that (`ChatNetwork.mark`).
        var marks: Set<String> = []
    }
    private struct State {
        var queue: Int32 = -1
        var app: pid_t = 0
        var families: [UUID: Family] = [:]
        var whose: [pid_t: UUID] = [:]
        /// What has ended, for `remembered`, with `apps` for what is no chat's own: on a busy Mac macOS tells of a short one's connection when the
        /// program is over, at a load of 100 for every third.
        var ended: [pid_t: (chat: UUID, entry: ProcessEntry, at: ContinuousClock.Instant)] = [:]
        /// From the app's earlier run.
        var before: [ProcessLeft] = []
        /// The ports the engines listen at.
        var engines: Set<Int> = []
        /// The chats' programs, as last told of.
        var told: Set<ProcessLeft> = []
        var tell: (@Sendable ([ProcessLeft]) -> Void)?
        /// Only in the checks: every fork that macOS tells of is lost, and nobody looks by itself.
        var deaf = false
    }
    private let state = Mutex(State())
    private static let remembered: Duration = .seconds(30)
    /// What the app itself starts, such as git, that is no chat's.
    private let apps = UUID()

    // MARK: Following

    /// Begins to follow the app's own programs, before any chat starts. `tell`: the chats' programs each time those are others,
    /// for the next run of the app. Told while the app runs, as an app that is stopped or crashes has no last word, and macOS
    /// no longer says whose they are then.
    func start(app: pid_t = getpid(), before: [ProcessLeft] = [], tell: (@Sendable ([ProcessLeft]) -> Void)? = nil) {
        let queue = kqueue()
        state.withLock { state in
            guard state.queue < 0 else { if queue >= 0 { close(queue) }; return }
            state.queue = queue
            state.app = app
            state.before = before.filter { left in ProcessTree.entry(left.pid)?.started == left.started }
            state.tell = tell
            guard queue >= 0 else { return }
            Self.ask(queue, app)
            #if TESTING
            var word = Event(ident: 0, filter: Int16(EVFILT_USER), flags: UInt16(EV_ADD | EV_CLEAR), fflags: 0, data: 0, udata: nil)
            _ = kevent(queue, &word, 1, nil, 0, nil)
            #endif
        }
        guard queue >= 0 else { return }
        let thread = Thread { [self] in listen(queue) }
        thread.name = "Chats' programs"
        // Little work, but at once: a program that forks twice and goes is only seen while it is there.
        thread.qualityOfService = .userInteractive
        thread.start()
    }
    #if TESTING
    /// From now on no fork is heard of, as if each had been over too quickly.
    func deafen() { state.withLock { $0.deaf = true } }
    /// Follows nothing any more, so that the checks after it are not slowed down. The thread that listens closes its queue
    /// itself: closed from here, the queue's number would be the next one's, and a thread that was not waiting just then would
    /// go on with that, and take the forks that the next one is told of.
    func stop() {
        state.withLock { state in
            var word = Event(ident: 0, filter: Int16(EVFILT_USER), flags: 0, fflags: 0x0100_0000, data: 0, udata: nil)
            if state.queue >= 0 { _ = kevent(state.queue, &word, 1, nil, 0, nil) }
            state = State()
        }
    }
    #endif
    /// A chat's program has started: what it starts from now on is the chat's, and what it started already.
    /// `kept`: its harness runs in the fence of Keep to This Folder.
    func follow(_ leader: ProcessEntry, chat: UUID, folder: String, mark: String? = nil, kept: Bool = false) {
        state.withLock { state in
            var family = state.families[chat] ?? Family()
            family.folder = folder
            family.began = min(family.began, leader.started)
            if !family.runs.contains(leader) { family.runs.append(leader) }
            if kept { family.kept.insert(leader) }
            if Self.launches(leader.pid) { family.ready[leader] = Self.now }
            family.groups.insert(leader.pid)
            if let mark { family.marks.insert(mark) }
            for (pid, member) in state.families[apps]?.members ?? [:] where member.root == leader.pid {
                state.families[apps]?.members[pid] = nil
                family.members[pid] = member
                Self.group(member.entry, &family)
                state.whose[pid] = chat
            }
            state.families[chat] = family
            if family.members[leader.pid]?.entry != leader { take(leader, root: leader.pid, under: nil, top: leader.started, into: chat, &state) }
            if state.queue >= 0 { Self.ask(state.queue, leader.pid, start: true) }
        }
    }
    /// The ports that the person's engines listen at. The app can start one itself, and what serves there is never a chat's to
    /// end, nor one that anybody has to look at: the chat's own model runs in it.
    func serve(_ ports: Set<Int>) { state.withLock { $0.engines = ports } }
    /// Whether nothing can have slipped away unseen: forks are told of, and macOS says whose a program is.
    var certain: Bool {
        let app = state.withLock { $0.queue >= 0 ? $0.app : 0 }
        return app > 0 && responsible(app) == app
    }

    /// NOTE_FORK and NOTE_EXIT, which Swift imports as different kinds of number.
    private typealias Event = Darwin.kevent
    /// The pause between two looks while a build starts one program after the other, in microseconds, and how many events in a
    /// quarter of a second are such a build. macOS keeps a program's forks for one answer meanwhile, but what lives for less than the
    /// pause is never seen: at 60 events an agent's burst of commands was a build, and one in eight of its programs was lost.
    private static let rest: UInt32 = 4_000, many = 240
    private static let forked: UInt32 = 0x4000_0000, exited: UInt32 = 0x8000_0000, became: UInt32 = 0x2000_0000
    /// `start`: a chat's shell, of which macOS also tells when it becomes another program.
    private static func ask(_ queue: Int32, _ pid: pid_t, start: Bool = false) {
        var event = Event(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_CLEAR),
                           fflags: forked | exited | (start ? became : 0), data: 0, udata: nil)
        _ = kevent(queue, &event, 1, nil, 0, nil)
    }
    private func listen(_ queue: Int32) {
        var events = [Event](repeating: Event(), count: 256), looked = ContinuousClock.now, busy = looked, window = looked, heard = 0
        while true {
            // While programs start and end, and until the newest has lived long enough to be told of, a look at what there is
            // every two seconds. Else it waits for the next one.
            var wait = timespec(tv_sec: 2, tv_nsec: 0)
            let count = ContinuousClock.now < busy ? kevent(queue, nil, 0, &events, 256, &wait) : kevent(queue, nil, 0, &events, 256, nil)
            if count < 0 { if errno == EINTR { continue } else { return } }
            #if TESTING
            guard state.withLock({ $0.queue == queue }) else { close(queue); return }
            #endif
            if count > 0 { busy = .now + Self.settled + .seconds(3) }
            state.withLock { state in
                for event in events.prefix(Int(count)) {
                    let pid = pid_t(truncatingIfNeeded: event.ident)
                    if event.fflags & Self.became != 0, let chat = state.whose[pid], let leader = state.families[chat]?.runs.last(where: { $0.pid == pid }),
                       state.families[chat]?.ready[leader] == nil, Self.launches(pid) { state.families[chat]?.ready[leader] = Self.now }
                    if event.fflags & Self.forked != 0, !state.deaf { look(under: pid, &state) }
                    if event.fflags & Self.exited != 0, let chat = state.whose.removeValue(forKey: pid), let member = state.families[chat]?.members.removeValue(forKey: pid) {
                        state.ended[pid] = (member.under == nil ? chat : apps, member.entry, .now)
                    }
                }
            }
            if ContinuousClock.now - looked > .seconds(2) {
                looked = .now
                let deaf = state.withLock { state in
                    if !state.ended.isEmpty { state.ended = state.ended.filter { looked - $0.value.at < Self.remembered } }
                    return state.deaf
                }
                if !deaf { report() }
            }
            if ContinuousClock.now - window > .milliseconds(250) {
                window = .now
                heard = 0
            }
            heard += Int(count)
            if heard > Self.many { usleep(Self.rest) }
        }
    }
    /// The children of a program that has forked, and theirs, as they may have forked before they were asked about.
    private func look(under pid: pid_t, _ state: inout State) {
        guard let chat = state.whose[pid] ?? (pid == state.app ? apps : nil) else { return }
        let parent = state.families[chat]?.members[pid]
        /// Asked of the parent once for all its children, and only when there is a new one.
        var above: ProcessStray.Kind??
        for child in Self.children(of: pid) where state.whose[child] == nil {
            guard let entry = ProcessTree.entry(child) else { continue }
            if above == nil { above = .some(parent.flatMap { under($0, in: chat, state) }) }
            take(entry, root: parent?.root ?? child, under: above ?? nil, top: top(entry, below: parent, in: chat, state), into: chat, &state)
        }
    }
    private func top(_ entry: ProcessEntry, below parent: Member?, in chat: UUID, _ state: State) -> Int64 {
        guard let parent else { return entry.started }
        // Its shell, which is the app's own child until the chat is known. One that lost its parent unseen is a root as well.
        let shell = chat == apps ? parent.entry.pid == parent.root : state.families[chat]?.runs.contains(parent.entry) == true
        return shell ? entry.started : parent.top
    }
    private static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1_000_000) }
    /// Whether a chat's shell has become the app's launcher, by the file it runs.
    static func launches(_ pid: pid_t) -> Bool { ProcessTree.arguments(of: pid).prefix(3).contains { ($0 as NSString).lastPathComponent == launcher } }
    static let launcher = "Shellstar.command"
    /// macOS's own, which nobody can change.
    private static let agent = "/usr/bin/ssh-agent"
    /// Whether the files of the person's shell started a program, or one that they started did. What works below one that holds
    /// the person's work, such as tmux, can be a chat's all the same: there each counts by its own start.
    private static func shells(_ member: Member, _ family: Family) -> Bool {
        !family.runs.contains(member.entry) && shells(member.under == nil ? member.top : member.entry.started, family)
    }
    private static func shells(_ began: Int64, _ family: Family) -> Bool {
        family.ready.contains { run, ready in began >= run.started && began < ready }
    }
    /// What a program starts that is not the chat's alone, or that starts an engine, is no more the chat's than that one.
    private func under(_ parent: Member, in chat: UUID, _ state: State) -> ProcessStray.Kind? {
        if let under = parent.under { return under }
        guard chat != apps, let told = ProcessTree.told(parent.entry.pid) else { return nil }
        return Self.begins(parent.entry.pid, told.arguments) ? .person : Self.apart(parent.entry, told, runs: state.families[chat]?.runs ?? [])
    }
    private func take(_ entry: ProcessEntry, root: pid_t, under: ProcessStray.Kind?, top: Int64, into chat: UUID, _ state: inout State) {
        guard entry.pid > 1, entry.pid != state.app, !entry.zombie else { return }
        state.families[chat, default: Family()].members[entry.pid] = Member(entry: entry, root: root, under: under, top: top)
        state.whose[entry.pid] = chat
        if chat != apps { Self.group(entry, &state.families[chat]!) }
        if state.queue >= 0 { Self.ask(state.queue, entry.pid) }
        look(under: entry.pid, &state)
    }
    private static func group(_ entry: ProcessEntry, _ family: inout Family) {
        for number in [entry.group, getsid(entry.pid)] where number > 1 && number != getpgrp() && number != getsid(0) { family.groups.insert(number) }
    }
    private static func children(of pid: pid_t) -> [pid_t] {
        var room = 64
        while true {
            var list = [pid_t](repeating: 0, count: room)
            let count = Int(proc_listchildpids(pid, &list, Int32(room * MemoryLayout<pid_t>.stride)))
            if count < room { return list.prefix(max(count, 0)).filter { $0 > 1 } }
            room *= 4
        }
    }

    // MARK: What has left the tree

    /// What a chat started that runs outside its living tree now, in all runs of its row, but for what the person's own shell
    /// started. `table`: a look at all processes.
    func strays(of chat: UUID, in table: [ProcessEntry] = ProcessTree.table()) -> [ProcessStray] {
        state.withLock { state in
            find(in: table, &state)
            return strays(of: chat, in: table, state)
        }
    }
    /// Of those, what can undo the fence a chat has now. A sandbox is handed on to every child and never shed, so what has none
    /// below a start that was kept is not the harness's, nor its commands': the launcher started it. And in a row whose starts
    /// were all kept nothing that nobody saw start can be the chat's. Nor does SSH's agent undo it, whoever started it, as a
    /// harness does that reads the person's shell files for its commands: it does nothing but answer at its socket, which is shut.
    func loose(of chat: UUID, in table: [ProcessEntry] = ProcessTree.table()) -> [ProcessStray] {
        state.withLock { state in
            find(in: table, &state)
            let all = strays(of: chat, in: table, state).filter { ProcessTree.executable(of: $0.entry.pid) != Self.agent }
            guard let family = state.families[chat], !family.kept.isEmpty else { return all }
            let always = family.runs.allSatisfy(family.kept.contains)
            return all.filter { stray in
                if let member = family.members[stray.entry.pid], member.entry == stray.entry {
                    return !always && !(family.runs.last { $0.pid == member.root }.map(family.kept.contains) ?? false)
                }
                return !always || state.before.contains { $0.pid == stray.entry.pid && $0.started == stray.entry.started }
            }
        }
    }
    /// The chat a program belongs to that is in no chat's living tree, when it is the chat's own.
    func owns(_ entry: ProcessEntry, leader: ProcessEntry, in table: [ProcessEntry]) -> Bool {
        let chat = state.withLock { state in state.families.first { $0.value.runs.contains(leader) }?.key }
        return chat.map { strays(of: $0, in: table).contains { $0.entry == entry && $0.kind == .own } } ?? false
    }
    /// The chat whose own program this is, by what was seen as it started, without a look at all processes: in time for a
    /// command that lives for a moment, also when it is over by now. Nil for one that others use too, or that nobody saw start.
    func chat(of pid: pid_t) -> UUID? {
        if let ended = state.withLock({ state in state.whose[pid] == nil ? state.ended[pid] : nil }) {
            // The number may be another program's by now.
            return ended.chat != apps && ended.at.duration(to: .now) < Self.remembered && ProcessTree.entry(pid).map { $0 == ended.entry || $0.zombie } ?? true ? ended.chat : nil
        }
        guard let (chat, member) = state.withLock({ state in state.whose[pid].flatMap { chat in state.families[chat]?.members[pid].map { (chat, $0) } } }),
              chat != apps, member.under == nil, Self.kind(ProcessTree.executable(of: pid) ?? "", ProcessTree.arguments(of: pid)) == nil else { return nil }
        return chat
    }
    /// Whether it was seen as it ran, whosever it is: one that is over and was not seen can be anybody's.
    func saw(_ pid: pid_t) -> Bool { state.withLock { $0.whose[pid] != nil || $0.ended[pid] != nil } }
    /// A chat's own programs that were seen, those that have ended a moment ago included: what ran below what.
    func seen(of chat: UUID) -> [ProcessEntry] {
        state.withLock { state in (state.families[chat]?.members.values.map(\.entry) ?? []) + state.ended.values.filter { $0.chat == chat }.map(\.entry) }
    }
    /// The chat's row is gone. What it left is still known, by its folder.
    func forget(_ chat: UUID) {
        let table = ProcessTree.table()
        state.withLock { state in
            guard let family = state.families[chat] else { return }
            find(in: table, &state)
            state.before += strays(of: chat, in: table, state).filter { $0.kind != .unclear }
                .map { ProcessLeft(pid: $0.entry.pid, started: $0.entry.started, folder: family.folder) }
            for pid in Array(state.families[chat]?.members.keys ?? [:].keys) { state.whose[pid] = nil }
            state.families[chat] = nil
            state.ended = state.ended.filter { $0.value.chat != chat }
        }
        report()
    }

    private func strays(of chat: UUID, in table: [ProcessEntry], _ state: State) -> [ProcessStray] {
        guard let family = state.families[chat] else { return [] }
        let live = Dictionary(table.filter { !$0.zombie }.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let tree = Set(family.runs.filter { live[$0.pid] == $0 }.flatMap { ProcessTree.members(of: $0.pid, in: table) }.map(\.pid))
        var found: [ProcessStray] = []
        for member in family.members.values where !tree.contains(member.entry.pid) && !Self.shells(member, family) {
            guard let now = live[member.entry.pid], now == member.entry else { continue }
            // While macOS says nothing of one that runs, it may be an engine. That is for this look alone: one that is just
            // becoming another program, or ending, is not read either.
            let kind = member.under ?? ProcessTree.told(now.pid).map { Self.apart(now, $0, runs: []) } ?? (ProcessTree.alive(now) ? .person : nil)
            found.append(ProcessStray(entry: now, kind: kind ?? .own))
        }
        let taken = Set(found.map(\.entry))
        // One from the app's earlier run, or of a row that has gone, may be any chat's in its folder.
        for left in state.before where left.folder == family.folder {
            guard let now = live[left.pid], now.started == left.started, !taken.contains(now), !tree.contains(now.pid) else { continue }
            found.append(ProcessStray(entry: now, kind: .unclear))
        }
        for entry in unknown(in: table, state) where entry.started >= family.began && !tree.contains(entry.pid) && !Self.shells(entry.started, family) { found.append(ProcessStray(entry: entry, kind: .unclear)) }
        guard !found.isEmpty else { return [] }
        // The engine, and what works below it: what serves at an engine's port. By its name alone only one that nobody saw start
        // and whose words say that it serves: any other is named, as the chat may have started it, and with it a harness.
        var engine: Set<pid_t> = []
        for (index, stray) in found.enumerated() {
            let pid = stray.entry.pid
            if stray.kind == .unclear, Self.serves(ProcessTree.executable(of: pid) ?? "", ProcessTree.arguments(of: pid)) { engine.insert(pid); continue }
            guard !state.engines.isEmpty else { continue }
            if let open = ports(pid) { if !open.isDisjoint(with: state.engines) { engine.insert(pid) } }
            // It may be an engine: it is named, and not ended.
            else if stray.kind == .own, ProcessTree.alive(stray.entry) { found[index].kind = .person }
        }
        // What works below one that is not the chat's alone goes with it.
        var kinds = Dictionary(uniqueKeysWithValues: found.map { ($0.entry.pid, $0.kind) }), spread = true
        while spread {
            spread = false
            for (index, stray) in found.enumerated() where stray.kind == .own {
                guard let above = kinds[stray.entry.parent], above != .own else { continue }
                found[index].kind = above
                kinds[stray.entry.pid] = above
                spread = true
            }
        }
        var grew = !engine.isEmpty
        while grew {
            grew = false
            for stray in found where engine.contains(stray.entry.parent) && engine.insert(stray.entry.pid).inserted { grew = true }
        }
        return found.filter { !engine.contains($0.entry.pid) }.sorted { $0.entry.started < $1.entry.started }
    }
    /// Takes in what nobody saw start: whatever a known program has started, and one whose parent has gone, by its group or
    /// session or by the chat's mark. Only with macOS's word that it is ours, where macOS gives that.
    private func find(in table: [ProcessEntry], _ state: inout State) {
        let runs = Set(table.filter { !$0.zombie })
        for (chat, family) in state.families {
            for (pid, member) in family.members where !runs.contains(member.entry) {
                // It may have started since the table was read.
                guard ProcessTree.entry(pid) != member.entry else { continue }
                state.families[chat]?.members[pid] = nil
                if state.whose[pid] == chat { state.whose[pid] = nil }
            }
        }
        var grew = true
        while grew {
            grew = false
            for entry in table where state.whose[entry.pid] == nil && !entry.zombie {
                guard let chat = state.whose[entry.parent], let parent = state.families[chat]?.members[entry.parent] else { continue }
                take(entry, root: parent.root, under: under(parent, in: chat, state), top: top(entry, below: parent, in: chat, state), into: chat, &state)
                grew = true
            }
        }
        let user = getuid(), orphans = table.filter { $0.parent == 1 && $0.user == user && $0.pid != state.app && state.whose[$0.pid] == nil && !$0.zombie }
        let marked = state.families.contains { !$0.value.marks.isEmpty }
        for entry in orphans where ours(entry.pid, state.app) != false {
            let session = getsid(entry.pid)
            var chat = state.families.first { $0.key != apps && ($0.value.groups.contains(entry.group) || $0.value.groups.contains(session)) }?.key
            // Read once for all the chats: an account has hundreds of such programs, and this is asked every second.
            if chat == nil, marked {
                let environment = ProcessTree.environment(of: entry.pid)
                chat = state.families.first { !$0.value.marks.isDisjoint(with: environment) }?.key
            }
            if let chat { take(entry, root: entry.pid, under: nil, top: entry.started, into: chat, &state) }
        }
        // A group's number can be another's once nobody has it.
        let used = Set(table.map(\.group)).union(state.whose.keys.map { getsid($0) }).union(table.map(\.pid))
        for chat in state.families.keys where chat != apps { state.families[chat]?.groups.formIntersection(used) }
    }
    /// Ours by macOS's word, and seen by nobody as it started. None where macOS does not hold the app itself responsible, as
    /// when it was started from a terminal: then all of that terminal's programs would be among them.
    private func unknown(in table: [ProcessEntry], _ state: State) -> [ProcessEntry] {
        guard state.app > 0, responsible(state.app) == state.app else { return [] }
        let user = getuid()
        return table.filter { entry in
            entry.parent == 1 && entry.user == user && !entry.zombie && entry.pid != state.app && state.whose[entry.pid] == nil
                && responsible(entry.pid) == state.app && !Self.service(ProcessTree.executable(of: entry.pid) ?? "")
                && !state.before.contains { $0.pid == entry.pid && $0.started == entry.started }
        }
    }
    /// How long a program has lived before it is worth telling of: a build starts thousands that don't.
    private static let settled: Duration = .seconds(10)
    /// Tells of the chats' programs, when those are others than before. `all`: also of the newest, as the app quits.
    func report(all: Bool = false) {
        let table = ProcessTree.table(), young = all ? Int64.max : Int64((Date().timeIntervalSince1970 - Self.settled / .seconds(1)) * 1_000_000)
        let news: (tell: @Sendable ([ProcessLeft]) -> Void, left: [ProcessLeft])? = state.withLock { state in
            find(in: table, &state)
            state.before.removeAll { left in !table.contains { $0.pid == left.pid && $0.started == left.started } }
            var left = Set(state.before)
            for (chat, family) in state.families where chat != apps {
                for member in state.families[chat]?.members.values ?? [:].values where member.entry.started < young && !Self.shells(member, family) {
                    left.insert(ProcessLeft(pid: member.entry.pid, started: member.entry.started, folder: family.folder))
                }
            }
            guard left != state.told else { return nil }
            state.told = left
            return state.tell.map { ($0, left.sorted { $0.started < $1.started }) }
        }
        if let news { news.tell(news.left) }
    }

    // MARK: Whose a program is

    /// The process that macOS holds responsible for one: the app that started it, whatever has become of its parents. Nil
    /// where macOS does not say. A function without a header, so it may be missing one day: then only what was seen counts.
    static func responsible(_ pid: pid_t) -> pid_t? {
        typealias Ask = @convention(c) (pid_t) -> pid_t
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        let answer = unsafeBitCast(found, to: Ask.self)(pid)
        return answer > 0 ? answer : nil
    }
    /// Whether macOS holds the same process responsible for it as for the app. Nil where it does not say.
    private func ours(_ pid: pid_t, _ app: pid_t) -> Bool? {
        guard let own = responsible(app), let other = responsible(pid) else { return nil }
        return own == other
    }
    /// A part of an app that macOS runs for it, such as a web page's.
    private static func service(_ path: String) -> Bool { path.contains(".xpc/Contents/MacOS/") || path.contains(".appex/Contents/MacOS/") || path.hasPrefix("/System/") }

    /// Why a program that has left its chat's tree is not the chat's alone. `runs`: only for one that is no longer below one
    /// of these, as the harness itself is in its own chat.
    private static func apart(_ entry: ProcessEntry, _ told: Told, runs: [ProcessEntry]) -> ProcessStray.Kind? {
        if told.environment.contains(EngineRun.mark) { return .person }
        let words = told.arguments, path = ProcessTree.executable(of: entry.pid) ?? words.first ?? ""
        guard let kind = kind(path, words) else { return nil }
        // An engine is nobody's from its start, also while the launcher in a chat still waits below that chat for it to answer.
        if serves(path, words) { return kind }
        var at = entry, steps = 0
        while !runs.isEmpty, steps < 64 {
            if runs.contains(at) || runs.contains(where: { $0.pid == at.group }) { return nil }
            guard at.parent > 1, let parent = ProcessTree.entry(at.parent) else { break }
            at = parent
            steps += 1
        }
        return kind
    }
    /// What a program is by its file and its words, when it is one that others may count on.
    static func kind(_ path: String, _ words: [String]) -> ProcessStray.Kind? {
        if let name = harness(path, words) { return .shared(name) }
        if app(path) || engine(path, words) || model(path, words) { return .person }
        let name = (path as NSString).lastPathComponent.lowercased()
        return holders.contains(name) || name.hasPrefix("qemu-system-") ? .person : nil
    }
    /// Whether an engine's program was started to serve, and not to start a harness, as `omlx-cli launch codex` does.
    static func serves(_ path: String, _ words: [String]) -> Bool {
        engine(path, words) && !words.contains("launch") && words.dropFirst().prefix(4).contains { $0 == "serve" || $0 == "start" }
    }
    /// Whether a program is oMLX or Ollama, or one that they start, by its name. The person's model may run in it.
    static func engine(_ path: String, _ words: [String]) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return ["ollama", "omlx", "omlx-cli"].contains(name) || ["/ollama.app/", "/omlx.app/"].contains(where: path.lowercased().contains)
            || words.dropFirst().prefix(2).contains { $0 == "omlx.cli" || ($0 as NSString).lastPathComponent == "omlx" } || EngineDoor.runsSplash(words)
    }
    /// Whether a program serves a model by its name, as a custom endpoint may be: a chat can have started it, and by now the
    /// chats' own model runs in it. It can be loading one for minutes before it listens at a port.
    private static func model(_ path: String, _ words: [String]) -> Bool {
        (path as NSString).lastPathComponent.lowercased() == "llama-server" || words.dropFirst().prefix(2).contains { ($0 as NSString).lastPathComponent == "mlx_lm.server" }
    }
    /// Whether it is the app's own helper that starts an engine, `--run ollama start`: what it starts is an engine from its
    /// first moment, whatever its file is called. Nil while macOS doesn't say it of one that runs.
    private static func begins(_ pid: pid_t) -> Bool? {
        guard let entry = ProcessTree.entry(pid), !entry.zombie else { return false }
        guard let told = ProcessTree.told(pid) else { return ProcessTree.alive(entry) ? nil : false }
        return begins(pid, told.arguments)
    }
    private static func begins(_ pid: pid_t, _ all: [String]) -> Bool {
        let words = all.dropFirst()
        guard words.count == 3, words.first == "--run", words.last == "start" else { return false }
        // By the name it was started with too: a file with several names has any of them for macOS, the one that was looked up last.
        return [ProcessTree.executable(of: pid), all.first].contains { (($0 ?? "") as NSString).lastPathComponent == NetChain.helper }
    }
    private typealias Told = (arguments: [String], environment: [String])
    /// Whether it is an engine that the helper has started, by the mark it carries, or one by its name. Where macOS hides its
    /// environment, whoever started it is asked. Nil while macOS doesn't say.
    private static func engine(_ entry: ProcessEntry) -> Bool? {
        guard let told = ProcessTree.told(entry.pid) else { return ProcessTree.alive(entry) ? nil : false }
        if told.environment.contains(EngineRun.mark) || serves(ProcessTree.executable(of: entry.pid) ?? told.arguments.first ?? "", told.arguments) { return true }
        return told.environment.isEmpty ? begins(entry.parent) : false
    }
    /// The engines among a chat's processes, and what works below them. The launcher in a chat can start one, and until it
    /// answers it is below that chat; a moment later it is nobody's. Each leads a session of its own (`EngineRun.detach`): one
    /// that was typed into the chat's terminal ends with it, as anything else there. `known`: those of an earlier look, for
    /// what they have started since. `unsaid`: of these macOS doesn't say it just now.
    static func engines(among entries: [ProcessEntry], with known: Set<ProcessEntry> = []) -> (engines: Set<ProcessEntry>, unsaid: Set<ProcessEntry>) {
        var found = known, unsaid: Set<ProcessEntry> = []
        for entry in entries where !known.contains(entry) && getsid(entry.pid) == entry.pid {
            switch engine(entry) {
            case true?: found.insert(entry)
            case nil: unsaid.insert(entry)
            case false?: break
            }
        }
        func below(_ some: inout Set<ProcessEntry>) {
            var numbers = Set(some.map(\.pid)), grew = !some.isEmpty
            while grew {
                grew = false
                for entry in entries where numbers.contains(entry.parent) && numbers.insert(entry.pid).inserted { some.insert(entry); grew = true }
            }
        }
        below(&found)
        below(&unsaid)
        return (found, unsaid.subtracting(found))
    }
    /// A terminal's server, which the person may be attached to, and virtual machines, whose disk a kill can damage.
    private static let holders: Set<String> = ["tmux", "screen", "zellij", "abduco", "dtach", "colima", "lima", "limactl", "vfkit", "krunkit", "podman", "docker", "orbstack", "orb"]
    /// An app from an Applications folder, or a part of it. Not a tool that an app only brings along, as Xcode has its Python.
    static func app(_ path: String) -> Bool {
        guard let end = path.range(of: ".app/"), ["/Applications/", home + "/Applications/", "/System/Applications/"].contains(where: path.hasPrefix) else { return false }
        return ["Contents/MacOS/", "Contents/Frameworks/", "Contents/Helpers/"].contains { path[end.upperBound...].hasPrefix($0) }
    }
    /// The harness that a program is, by its file, or for one that an interpreter runs by its script.
    private static func harness(_ path: String, _ words: [String]) -> String? {
        let parts = path.split(separator: "/").map(String.init), name = parts.last ?? ""
        let known = Dictionary(Harness.known.flatMap { harness in [(harness.id, harness.id)] }, uniquingKeysWith: { first, _ in first })
        if let id = known[name] { return id }
        // The terminals that OpenCode's service keeps for all its chats.
        if name == "opencode-pty" { return "opencode" }
        // Claude Code's file is called after its version.
        if parts.contains("claude"), parts.contains("versions") { return "claude" }
        // A script of the chat's own can be called pi.py: only the command itself counts, or the harness's package.
        guard NetChain.interpreters.contains(where: { name.lowercased().hasPrefix($0) }) else { return nil }
        for word in words.dropFirst().prefix(3) {
            if let id = known[(word as NSString).lastPathComponent] { return id }
            let npm = "npm install -g "
            if let one = Harness.known.first(where: { $0.install.hasPrefix(npm) && word.contains("/node_modules/" + $0.install.dropFirst(npm.count) + "/") }) { return one.id }
        }
        return nil
    }

    // MARK: Ending

    /// Asks the chat's own strays to end, and waits for them. What has not ended after `patience` is returned, and not killed:
    /// a database that is writing needs its time, and the window names what is left.
    @concurrent static func end(_ strays: [ProcessStray], patience: Duration = .seconds(10)) async -> [ProcessStray] {
        for stray in strays where ProcessTree.alive(stray.entry) {
            kill(stray.entry.pid, SIGTERM)
            // A stopped program acts on it once it goes on.
            kill(stray.entry.pid, SIGCONT)
        }
        let clock = ContinuousClock(), end = clock.now + patience
        var left = strays
        while true {
            left.removeAll { !ProcessTree.alive($0.entry) }
            if left.isEmpty || clock.now >= end { return left }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}
