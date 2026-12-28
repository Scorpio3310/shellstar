import Foundation
import Darwin
import Synchronization

/// Newline-delimited JSON as it comes in, cut into lines. A line stays bytes until its break has come, so a character
/// that one read cut in two is whole again, and nothing is decoded here. Each read is searched once, however long the
/// line it belongs to grows.
struct ChatLines: Sendable {
    enum Piece: Equatable, Sendable {
        /// One line without its break, and without a carriage return before it. Empty lines are passed over.
        case line(Data)
        /// A line longer than `limit`, passed over: only its length is known.
        case overlong(Int)
    }
    /// A harness may put a whole file, or a long command's output, into one message.
    static let standardLimit = 64 << 20
    let limit: Int
    /// The start of a line whose break has not come yet.
    private var buffer: [UInt8] = []
    /// How long the overlong line that is being passed over is so far.
    private var skipped: Int?

    init(limit: Int = ChatLines.standardLimit) { self.limit = limit }

    mutating func feed(_ data: Data) -> [Piece] { data.withUnsafeBytes { feed($0) } }
    mutating func feed(_ chunk: UnsafeRawBufferPointer) -> [Piece] {
        guard let base = chunk.baseAddress, !chunk.isEmpty else { return [] }
        var pieces: [Piece] = [], offset = 0
        while offset < chunk.count {
            let rest = chunk.count - offset
            guard let found = memchr(base + offset, 0x0A, rest) else {
                if let length = skipped {
                    skipped = length + rest
                } else if buffer.count + rest > limit {
                    skipped = buffer.count + rest
                    buffer = []
                } else {
                    buffer.append(contentsOf: UnsafeRawBufferPointer(rebasing: chunk[offset...]))
                }
                break
            }
            let end = base.distance(to: UnsafeRawPointer(found)), length = end - offset
            if let skipped {
                pieces.append(.overlong(skipped + length))
                self.skipped = nil
            } else if buffer.count + length > limit {
                pieces.append(.overlong(buffer.count + length))
                buffer = []
            } else {
                buffer.append(contentsOf: UnsafeRawBufferPointer(rebasing: chunk[offset ..< end]))
                if let line = take() { pieces.append(.line(line)) }
            }
            offset = end + 1
        }
        return pieces
    }
    /// The last line, which a program that ends may leave without its break.
    mutating func finish() -> [Piece] {
        defer { skipped = nil; buffer = [] }
        if let skipped { return [.overlong(skipped)] }
        return take().map { [.line($0)] } ?? []
    }
    private mutating func take() -> Data? {
        if buffer.last == 0x0D { buffer.removeLast() }
        // A buffer that held a long line is let go of, and a short one kept for the next.
        defer { buffer.removeAll(keepingCapacity: buffer.capacity <= 1 << 16) }
        return buffer.isEmpty ? nil : Data(buffer)
    }

    /// One message as a line. Nil for a message with a line break of its own, which would make it two.
    static func frame(_ message: Data) -> Data? {
        guard !message.isEmpty, !message.contains(0x0A) else { return nil }
        return message + [0x0A]
    }
}

/// A chat's program on pipes rather than a terminal, for the Chat view, which speaks with its harness in lines of JSON.
///
/// It starts as a chat in the window starts (see `ChatLaunch` and `ChatLaunch.piped(_:)`): the account's login shell
/// runs the launcher script, which starts the harness under Block Internet's sandbox and with the chat's proxy, only
/// with pipes for standard input, output and error. Like a terminal's shell it leads a session and a process group of
/// its own, which hold what it starts. An interrupt is Ctrl+C, SIGINT to that group, and the end is that of a closed
/// terminal (`ProcessTree.end`: SIGHUP, then SIGTERM, then SIGKILL). Nothing else the app has open is passed on.
///
/// The shell runs the person's startup files first, with these pipes as its own. Whatever reads standard input there
/// would get the chat's messages: a shell that took the place of the first one (`exec fish`) ran a message's lines as
/// commands, and a `read` ate the harness's first request. So a chat's pipe is shut until the launcher script says, in a
/// line made for this launch, that it holds the pipes (`Gate`): nothing is written before, and what was said before is
/// the shell's and not the harness's. The engines wait for it (`ready`).
final class ChatPipe: Sendable {
    enum Output: Equatable, Sendable {
        /// One line of standard output, without its break.
        case line(Data)
        /// A line longer than `ChatLines.standardLimit`, passed over.
        case overlong(Int)
        /// A line of standard error, where the shell, the launcher script and the harness say what went wrong.
        case errorLine(String)
        /// The program has ended, with its exit status, or 128 and the number of the signal that ended it. The last.
        case ended(Int32)
    }
    enum Fault: LocalizedError, Equatable {
        case spawn(String, Int32)
        var errorDescription: String? {
            switch self {
            case .spawn(let program, let code): "Can't start \((program as NSString).lastPathComponent): \(String(cString: strerror(code)))."
            }
        }
    }
    /// What a chat's pipe waits for before anything is written to it.
    struct Gate: Equatable, Sendable {
        /// The whole line the launcher script writes on standard output once it holds the pipes.
        var line: Data
        /// A word of the launch's, which the shell has among its own, and the script after it. A program without it has
        /// taken the shell's place, and will never get to the script.
        var word: String
        /// How long the startup files may take, while the Mac is awake. A shell that sets up nvm, conda and the like can
        /// need many seconds; one that waits for an answer waits for ever.
        var patience = Duration.seconds(120)
        /// How often the shell is looked at meanwhile.
        var look = Duration.milliseconds(500)
    }
    /// Why the shell never got to the launcher script.
    enum Detour: Equatable, Sendable {
        /// It ended, with its exit status and the last it said on standard error.
        case ended(Int32, said: [String])
        /// Another program took its place.
        case replaced(String)
        /// Its startup files did not come to their end in this time.
        case endless(Duration)

        var problem: ChatSetupProblem {
            let words: String, advice: String
            switch self {
            case .ended(let status, let said):
                words = "Your shell ended before the chat could start" + (status == 0 ? "" : " (exit code \(status))") + "."
                    + (said.isEmpty ? "" : " It said: “\(said.joined(separator: " / "))”.")
                advice = "Check what its startup files do, such as ~/.zshrc and ~/.zprofile, then send the message again."
            case .replaced(let program):
                words = "A startup file of your shell runs \(program) in the shell’s place, so the chat could not start."
                advice = "Let that file do so only in a terminal, as with [[ -t 0 ]] && exec \(program), then send the message again."
            case .endless(let time):
                words = "Your shell’s startup files had not finished after \(time.formatted(.units(allowed: [.minutes, .seconds], width: .wide))). "
                    + "One of them may wait for an answer, which can’t be given in the Chat view."
                advice = "Let that file ask only in a terminal, as after [[ -t 0 ]], then send the message again."
            }
            return ChatSetupProblem(title: "Your shell didn’t start the chat", words: words, advice: advice)
        }
    }
    /// How long a line of standard error may be. Only people read those.
    static let errorLimit = 64 << 10
    /// How long the end of standard output is waited for once the program has ended: what it started may hold the pipe.
    static let drain = 2.0

    let pid: pid_t
    /// The program as the kernel listed it when it started, which tells it from a later process with the same number.
    let leader: ProcessEntry?
    /// What the program says, until `Output.ended`.
    let output: AsyncStream<Output>
    private let continuation: AsyncStream<Output>.Continuation
    /// Writes go out one after another, away from the caller: a program that does not read can hold one up.
    private let writes = DispatchQueue(label: "Shellstar.ChatPipe.input")
    private let state: Mutex<State>
    private struct State {
        /// The write end of standard input, until it is closed. Only the queue of writes closes it.
        var input: Int32?
        /// Whether messages are still taken: not once the input is to be closed.
        var taking = true
        /// How the program ended, once it has been collected.
        var status: Int32?
        var outputDone = false
        var finished = false
        /// What was still running in the program's group and session when it ended.
        var leftovers: [ProcessEntry] = []
        /// Whether the program holds the pipes: at once without a gate.
        var open: Bool
        /// Why it never will.
        var refusal: ChatEngineError?
        /// Who waits to hear which.
        var waiters: [CheckedContinuation<Void, any Error>] = []
        /// The last lines of standard error from before the gate opened, for `Detour.ended`.
        var said: [String] = []
        var errorsDone = false
    }
    private let gate: Gate?

    /// Held while the pipes are made, until they are close-on-exec, and while a terminal's program is forked (`forking`).
    /// A fork passes on every descriptor that is not close-on-exec, and a terminal's program that got the end of a
    /// pipe would hold it open: the program on the pipe's other end would never see it close.
    private static let spawning = Mutex(())
    /// Runs `body`, a fork of a terminal's program, while no pipe of a chat's is open without close-on-exec.
    static func forking(_ body: () -> Void) { spawning.withLock { _ in body() } }

    /// A chat's launch, as `ChatLaunch.make` and `piped(_:)` made it. It starts where its shell starts, the home folder.
    /// `patience`: another time for the shell's startup files than `Gate.patience`, for the checks.
    static func start(_ launch: ChatLaunch, patience: Duration? = nil) throws -> ChatPipe {
        var gate = launch.gate
        if let patience { gate?.patience = patience }
        return try start([launch.executable] + launch.arguments, environment: launch.environment, directory: launch.start, gate: gate)
    }
    /// Any program, with its words, an environment of `KEY=VALUE` entries and a folder to start in. The checks start
    /// small scripts this way. With a `gate` the pipe is shut until its line has come.
    static func start(_ command: [String], environment: [String], directory: String, gate: Gate? = nil) throws -> ChatPipe {
        guard let program = command.first, program.hasPrefix("/") else { throw Fault.spawn(command.first ?? "", ENOENT) }
        var input: [Int32] = [-1, -1], output: [Int32] = [-1, -1], errors: [Int32] = [-1, -1]
        // No other program the app starts gets these, and a program that stops reading does not end the app. A
        // terminal's start forks and passes on whatever is not close-on-exec yet, so the two do not overlap.
        let made: Int32 = spawning.withLock { _ in
            guard pipe(&input) == 0, pipe(&output) == 0, pipe(&errors) == 0 else { return errno }
            for fd in input + output + errors { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
            return 0
        }
        guard made == 0 else {
            for fd in input + output + errors where fd >= 0 { close(fd) }
            throw Fault.spawn(program, made)
        }
        _ = fcntl(input[1], F_SETNOSIGPIPE, 1)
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
        posix_spawn_file_actions_adddup2(&actions, input[0], 0)
        posix_spawn_file_actions_adddup2(&actions, output[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errors[1], 2)
        posix_spawn_file_actions_addchdir(&actions, directory)
        let command = FileMask.handing(command)
        let arguments = command.map { strdup($0) } + [nil]
        let values = environment.map { strdup($0) } + [nil]
        defer { (arguments + values).forEach { free($0) } }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, command[0], &actions, &attributes, arguments, values)
        // The program's ends are its own now.
        close(input[0]); close(output[1]); close(errors[1])
        guard code == 0 else {
            close(input[1]); close(output[0]); close(errors[0])
            throw Fault.spawn(program, code)
        }
        let started = ChatPipe(pid: pid, input: input[1], gate: gate)
        started.listen(output: output[0], errors: errors[0])
        if let gate { Task { await started.watch(gate) } }
        return started
    }

    private init(pid: pid_t, input: Int32, gate: Gate?) {
        self.pid = pid
        self.gate = gate
        leader = ProcessTree.entry(pid)
        (output, continuation) = AsyncStream.makeStream(of: Output.self)
        state = Mutex(State(input: input, open: gate == nil))
    }

    // MARK: The gate

    /// Returns once the program holds the pipes and takes what is sent, at once for one without a gate. Throws why it
    /// never will (`Detour`), or that the chat was stopped first.
    func ready() async throws {
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
            let known: Result<Void, any Error>? = state.withLock { state in
                if state.open { return .success(()) }
                if let refusal = state.refusal { return .failure(refusal) }
                state.waiters.append(waiter)
                return nil
            }
            if let known { waiter.resume(with: known) }
        }
    }
    /// Whether the shell is still at its startup files after `time`.
    func slow(after time: Duration) async -> Bool {
        try? await Task.sleep(for: time)
        return state.withLock { !$0.open && $0.refusal == nil }
    }
    private func open() { settle { $0.open = true } }
    private func refuse(_ detour: Detour) {
        // A chat that was stopped has nothing to put right.
        settle { $0.refusal = $0.taking ? .setup(detour.problem) : .notRunning }
    }
    private func settle(_ change: (inout State) -> Void) {
        let (waiters, refusal) = state.withLock { state -> ([CheckedContinuation<Void, any Error>], ChatEngineError?) in
            guard !state.open, state.refusal == nil else { return ([], nil) }
            change(&state)
            defer { state.waiters = [] }
            return (state.waiters, state.refusal)
        }
        for waiter in waiters { if let refusal { waiter.resume(throwing: refusal) } else { waiter.resume() } }
    }
    /// Looks at the shell until it has got to the script: another program may take its place, and startup files may
    /// never come to their end. The engine then ends the program.
    private func watch(_ gate: Gate) async {
        // Time in which the Mac sleeps does not count.
        let clock = SuspendingClock(), began = clock.now
        var strayed = 0
        while state.withLock({ !$0.open && $0.refusal == nil && $0.status == nil }) {
            // Its words, as the kernel has them: none at all for one that has just gone.
            let words = ProcessTree.arguments(of: pid)
            strayed = words.isEmpty || words.contains(gate.word) ? 0 : strayed + 1
            // Twice in a row, so that a program on its way to another is not taken for the last.
            if strayed == 2 { return refuse(.replaced(Self.name(words[0]))) }
            if clock.now - began >= gate.patience { return refuse(.endless(gate.patience)) }
            try? await Task.sleep(for: gate.look)
        }
    }
    /// A program by the first of its words: "fish" for "-fish", as a login shell calls itself, and for its full path.
    private static func name(_ word: String) -> String {
        let last = (word as NSString).lastPathComponent
        return last.hasPrefix("-") ? String(last.dropFirst()) : last
    }

    /// How the program ended, once it has.
    var status: Int32? { state.withLock { $0.status } }

    /// Sends one message as a line of its own. False once the input is closed, for a message with a line break, and
    /// before the program holds the pipes (see `ready`).
    @discardableResult func send(_ message: Data) -> Bool {
        guard let line = ChatLines.frame(message) else { return false }
        return state.withLock { state in
            guard state.taking, state.open else { return false }
            writes.async { [self] in write(line) }
            return true
        }
    }
    /// A JSON object or array, written on one line.
    @discardableResult func send(json object: Any) -> Bool {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return false }
        return send(data)
    }
    /// Closes standard input once what was sent before has gone out. A program that reads its messages there takes
    /// that as the end.
    func closeInput() {
        state.withLock { state in
            state.taking = false
            writes.async { [self] in shut() }
        }
    }
    /// Ctrl+C: SIGINT to the program's process group, as a terminal sends it to the group in front. The launcher script
    /// passes over it while its harness runs, and the harness stops its turn. False once the program has ended.
    @discardableResult func interrupt() -> Bool {
        state.withLock { state in
            // Until the program has been collected, its number names its group and no other.
            guard state.status == nil else { return false }
            return kill(-pid, SIGINT) == 0
        }
    }
    /// Ends the program and everything it started, as closing a chat's terminal does, once its input is closed.
    /// Returns what is still running, which is nothing unless the kernel refuses.
    @concurrent @discardableResult func stop(grace: Duration = .seconds(2)) async -> [ProcessEntry] {
        closeInput()
        guard let leader else {
            state.withLock { state in if state.status == nil { kill(-pid, SIGKILL) } }
            return []
        }
        var targets = ProcessTree.targets(for: leader)
        targets.leftovers += state.withLock { $0.leftovers }
        return await ProcessTree.end(targets, grace: grace)
    }

    // MARK: Underneath

    private func listen(output: Int32, errors: Int32) {
        let reader = Thread { [self] in
            var shut = gate
            Self.read(output, limit: ChatLines.standardLimit) { pieces in
                for piece in pieces {
                    if let gate = shut {
                        // The shell's own output, until the script's line.
                        if piece == .line(gate.line) {
                            shut = nil
                            open()
                        }
                        continue
                    }
                    switch piece {
                    case .line(let line): continuation.yield(.line(line))
                    case .overlong(let length): continuation.yield(.overlong(length))
                    }
                }
            }
            let ended = state.withLock { state in
                state.outputDone = true
                return state.status != nil
            }
            if ended { finish() }
        }
        let complaints = Thread { [self] in
            Self.read(errors, limit: Self.errorLimit) { pieces in
                // As plain text, for the engines to show: the launcher's banner is coloured (see `TerminalText.output`).
                for case .line(let line) in pieces {
                    let text = TerminalText.output(String(decoding: line, as: UTF8.self))
                    guard !text.isEmpty else { continue }
                    state.withLock { state in
                        if !state.open { state.said = state.said.suffix(2) + [String(text.prefix(200))] }
                    }
                    continuation.yield(.errorLine(text))
                }
            }
            state.withLock { $0.errorsDone = true }
        }
        let waiter = Thread { [self] in collect() }
        reader.name = "Shellstar.ChatPipe.output"
        complaints.name = "Shellstar.ChatPipe.errors"
        waiter.name = "Shellstar.ChatPipe.wait"
        for thread in [reader, complaints, waiter] { thread.start() }
    }

    /// Reads a pipe to its end, in lines, and closes it.
    private static func read(_ fd: Int32, limit: Int, _ take: ([ChatLines.Piece]) -> Void) {
        var lines = ChatLines(limit: limit)
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                take(buffer.withUnsafeBytes { lines.feed(UnsafeRawBufferPointer(rebasing: $0[..<count])) })
            } else if count < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        take(lines.finish())
        close(fd)
    }

    /// Waits for the program to end and collects it. While it waits to be collected, its number still names its
    /// group and its session, so what it left there is found first, as for a terminal's shell.
    private func collect() {
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) != 0 && errno == EINTR {}
        let drained = state.withLock { state in
            if let leader { state.leftovers = ProcessTree.left(by: leader, in: ProcessTree.table()) }
            var raw: Int32 = 0, got: pid_t
            repeat { got = waitpid(pid, &raw, 0) } while got < 0 && errno == EINTR
            state.status = got == pid ? BenchProcess.decode(raw) : -1
            return state.outputDone
        }
        if drained { finish() } else {
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.drain) { [self] in finish() }
        }
    }
    private func finish() {
        let status: Int32? = state.withLock { state in
            guard !state.finished, let status = state.status else { return nil }
            state.finished = true
            return status
        }
        guard let status else { return }
        if state.withLock({ !$0.open && $0.refusal == nil }) {
            // What it said last says why, and may still be on its way.
            for _ in 0 ..< 30 where !state.withLock({ $0.errorsDone }) { Thread.sleep(forTimeInterval: 0.01) }
            refuse(.ended(status, said: state.withLock { $0.said }))
        }
        continuation.yield(.ended(status))
        continuation.finish()
    }

    /// Writes one line whole. A program that no longer reads gets nothing more: its input is closed.
    private func write(_ line: Data) {
        guard let fd = state.withLock({ $0.input }) else { return }
        let whole = line.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return true }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, base + offset, bytes.count - offset)
                if count > 0 { offset += count } else if count < 0 && errno == EINTR { continue } else { return false }
            }
            return true
        }
        if !whole { shut() }
    }
    /// Only on the queue of writes, so that no write is under way on a descriptor that is closed.
    private func shut() {
        state.withLock { state in
            state.taking = false
            if let fd = state.input { close(fd) }
            state.input = nil
        }
    }
}

extension ChatLaunch {
    /// What `SHELLSTAR_EMBEDDED` says to the launcher script for a chat on pipes.
    static let pipes = "pipes"
    /// The harness's own words for a chat on pipes, one a line, which the script puts first after "--".
    static let pipeWordsVariable = "SHELLSTAR_PIPE_WORDS"
    /// This launch's own word, which the script writes back after `readyMark` once it holds the pipes. A startup file
    /// that prints its environment prints the word, and never the line.
    static let readyVariable = "SHELLSTAR_PIPE_READY"
    static let readyMark = "shellstar-ready "

    /// For a line of standard error in which the launcher says what it left out of the folder's own words for the harness
    /// (`acp_folder_words`): what the chat says of it.
    static func leftOut(_ line: String, harness: String) -> ChatNote? {
        guard line.hasPrefix(AcpEngine.leftOutMark) else { return nil }
        let words = line.dropFirst(AcpEngine.leftOutMark.count).trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : ChatNote(level: .info, text: "\(Harness.named(harness).name) started without some of this folder's launch "
            + "options, which its Chat view does not take: \(words)")
    }

    /// The launcher's word before a sentence of the app's that the chat is to show as it starts (the script's `search_path`).
    static let noteMark = "shellstar-note: "
    static func note(_ line: String) -> ChatNote? {
        guard line.hasPrefix(noteMark) else { return nil }
        let text = line.dropFirst(noteMark.count).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : ChatNote(level: .info, text: text)
    }

    /// What the pipe of a chat waits for. Nil for a launch that `piped` did not make.
    var gate: ChatPipe.Gate? {
        guard let word = values[Self.readyVariable], !word.isEmpty else { return nil }
        return ChatPipe.Gate(line: Data((Self.readyMark + word).utf8), word: "--native")
    }

    /// The same chat on pipes, for `ChatPipe`. The launcher script is told so: it reads nothing from them and writes
    /// nothing to them itself, so that they are the harness's alone, and it starts the harness with `words`, such as
    /// Claude Code's stream-json options or Codex's `app-server`. Everything else stays as `make` set it: the shell,
    /// the environment, Block Internet's profile and the chat's proxy. Only a chat for the window can be one.
    /// `adding`: variables of the harness's own that only its stream takes, such as Claude Code's for its task list.
    /// The launch's environment by name.
    var values: [String: String] {
        var values: [String: String] = [:]
        for entry in environment {
            guard let cut = entry.firstIndex(of: "=") else { continue }
            values[String(entry[..<cut])] = String(entry[entry.index(after: cut)...])
        }
        return values
    }

    /// The same launch without one of its variables.
    func without(_ name: String) -> ChatLaunch {
        ChatLaunch(executable: executable, arguments: arguments, environment: environment.filter { !$0.hasPrefix(name + "=") }, directory: directory,
                   start: start, browserPass: browserPass, network: network, door: door, moveWords: moveWords)
    }

    func piped(_ words: [String], adding extra: [String: String] = [:]) throws -> ChatLaunch {
        guard !words.isEmpty, words.allSatisfy(printable) else { throw LauncherError.invalid }
        guard extra.allSatisfy({ !$0.key.isEmpty && $0.key.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") }
                                 && printable($0.value) }) else { throw LauncherError.invalid }
        var values = self.values
        guard values["SHELLSTAR_EMBEDDED"] == "1" else { throw LauncherError.invalid }
        values["SHELLSTAR_EMBEDDED"] = Self.pipes
        values[Self.pipeWordsVariable] = words.joined(separator: "\n")
        values[Self.readyVariable] = UUID().uuidString.lowercased()
        values.merge(extra) { $1 }
        return ChatLaunch(executable: executable, arguments: arguments, environment: ChatEnvironment.list(values),
                          directory: directory, start: start, browserPass: browserPass, network: network, door: door)
    }
}

/// One run of a chat's program on pipes, in the Chat view: what a run in a terminal keeps of its shell (see
/// `OpenChat.begin`). The program leads everything it starts, so the hooks and the browser's helper know the chat by
/// it, as they know a terminal's chat by its shell (`OpenChat.process`); the launch's own proxy is told of it, and from
/// then on counts the chat's connections for the Network view, and refuses them with Block Internet; and a Hermes
/// Agent chat's browser pass is kept while the run lasts. The engine starts the program away from the main actor
/// (`start`), and the chat ends the run once its program has gone, or once the chat has left Chat mode (`end`).
final class ChatPipeRun: Sendable {
    let chat: UUID
    /// How long the shell's startup files may take before the chat says that it waits for them, and who is told so, and
    /// when the wait is over.
    private let slow: Duration
    private let waiting: @Sendable (Bool) -> Void
    private let state = Mutex(State())
    private struct State {
        var leader: ProcessEntry?
        var network: ChatNetwork?
        var pass: HermesBrowser.Pass?
        var door: EngineDoor?
        var pipe: ChatPipe?
        var over = false
    }

    init(chat: UUID, slow: Duration = .seconds(4), waiting: @escaping @Sendable (Bool) -> Void = { _ in }) {
        self.chat = chat
        self.slow = slow
        self.waiting = waiting
    }

    /// The program, from its start until the run is over.
    var leader: ProcessEntry? { state.withLock { $0.leader } }
    var network: ChatNetwork? { state.withLock { $0.network } }
    var browserPass: HermesBrowser.Pass? { state.withLock { $0.pass } }
    var door: EngineDoor? { state.withLock { $0.door } }
    var over: Bool { state.withLock { $0.over } }
    /// How the newest program ended, once it has.
    var status: Int32? { state.withLock { $0.pipe }?.status }

    /// Starts the chat's launch on pipes, with the harness's `words` and `extra` variables (see `ChatLaunch.piped`).
    /// A run that is over starts nothing: the chat was closed or moved meanwhile. What the launch holds, its proxy and
    /// its pass, goes with a program that could not start, or with a run that ended while it started. An engine that
    /// starts its program again in the same run, as an ACP agent does on another model, has ended the one before: its
    /// proxy and pass go as the next one starts.
    func start(_ launch: ChatLaunch, words: [String], adding extra: [String: String] = [:]) throws -> ChatPipe {
        let pipe: ChatPipe
        do {
            guard !over else { throw ChatEngineError.notRunning }
            pipe = try ChatPipe.start(try launch.piped(words, adding: extra))
        } catch {
            Self.release(launch.network, launch.browserPass, launch.door)
            throw error
        }
        let (late, before) = state.withLock { state -> (Bool, (ChatNetwork?, HermesBrowser.Pass?, EngineDoor?)) in
            guard !state.over else { return (true, (nil, nil, nil)) }
            let before = (state.network, state.pass, state.door)
            state.door = launch.door
            state.leader = pipe.leader
            state.network = launch.network
            state.pass = launch.browserPass
            state.pipe = pipe
            // Within the lock, so that a run that ends meanwhile never leaves a proxy that counts as begun.
            if let leader = pipe.leader {
                launch.network?.begin(chat: chat, leader: leader)
                ProcessKin.shared.follow(leader, chat: chat, folder: launch.directory, mark: launch.network?.mark, kept: launch.kept)
            }
            return (false, before)
        }
        Task { [slow, waiting] in
            guard await pipe.slow(after: slow) else { return }
            waiting(true)
            try? await pipe.ready()
            waiting(false)
        }
        // The program before it in this run has ended: what it held goes.
        Self.release(before.0 === launch.network ? nil : before.0, before.1 == launch.browserPass ? nil : before.1, before.2 === launch.door ? nil : before.2)
        // The engine ends the program, as whatever ended the run ends the engine.
        if late { Self.release(launch.network, launch.browserPass, launch.door) }
        return pipe
    }

    /// The run is over: no process counts as the chat's by this program any more, the proxy stops and closes what went
    /// through it, and the pass's folder goes. Again does nothing.
    func end() {
        let (network, pass, door) = state.withLock { state -> (ChatNetwork?, HermesBrowser.Pass?, EngineDoor?) in
            defer { state = State(over: true) }
            return (state.network, state.pass, state.door)
        }
        Self.release(network, pass, door)
    }

    private static func release(_ network: ChatNetwork?, _ pass: HermesBrowser.Pass?, _ door: EngineDoor?) {
        network?.end()
        door?.leave()
        if let pass { HermesBrowser.discard(pass) }
    }
}
