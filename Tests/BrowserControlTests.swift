import AppKit

// The control socket's checks: a real socket, real clients, and real process trees that stand for chats.

extension Tests {
    static func browserControl(_ temp: URL) async throws {
        controlMapping()
        controlWire()
        // A socket's path has room for 103 bytes, and the checks' folder is deep in the temporary folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("oc-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        scratch.append(folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await controlSocket(folder)
        try await controlFiles(folder)
    }

    private static func controlMapping() {
        let a = UUID(), b = UUID(), c = UUID()
        let table = [
            ProcessEntry(pid: 1, parent: 0, group: 1),
            // Chat a: its shell, the harness, and the helper the harness started.
            ProcessEntry(pid: 100, parent: 1, group: 100), ProcessEntry(pid: 101, parent: 100, group: 101),
            ProcessEntry(pid: 102, parent: 101, group: 101),
            // Chat b.
            ProcessEntry(pid: 200, parent: 1, group: 200), ProcessEntry(pid: 201, parent: 200, group: 201),
            // Outside every chat.
            ProcessEntry(pid: 300, parent: 1, group: 300), ProcessEntry(pid: 301, parent: 300, group: 300),
            // A loop that no kernel makes, and a process that has exited.
            ProcessEntry(pid: 400, parent: 401, group: 400), ProcessEntry(pid: 401, parent: 400, group: 400),
            ProcessEntry(pid: 500, parent: 102, group: 500, zombie: true),
        ]
        let chats: [(id: UUID, leader: pid_t)] = [(a, 100), (b, 200)]
        func owner(_ pid: pid_t, _ leaders: [(id: UUID, leader: pid_t)] = chats) -> UUID? {
            BrowserControl.chat(owning: pid, leaders: leaders, table: table)
        }
        check(owner(102) == a, "A process two levels below a chat's shell belongs to that chat")
        check(owner(101) == a && owner(100) == a, "The harness and the shell itself belong to the chat")
        check(owner(201) == b, "A process of the other chat belongs to the other chat")
        check(owner(301) == nil && owner(300) == nil, "A process outside every chat belongs to none")
        check(owner(1) == nil && owner(0) == nil && owner(-1) == nil, "launchd, the kernel and no process belong to no chat")
        check(owner(999) == nil, "A process the table does not list belongs to no chat")
        check(owner(400) == nil, "A loop in the parents ends the walk without a chat")
        check(owner(500) == nil, "A process that has exited belongs to no chat")
        check(owner(102, [(a, 100), (c, 101)]) == c, "Of two shells above a process, the nearer one's chat has it")
        check(owner(102, [(a, 100), (b, 100)]) == nil, "A shell two chats claim gives neither of them its processes")
        check(owner(102, [(a, 100), (a, 100)]) == a, "The same chat listed twice is still that chat")
        check(owner(301, [(a, 1)]) == nil && owner(301, []) == nil, "launchd never stands for a chat, and no chats own nothing")

        let shells = [BrowserControl.Shell(id: a, pid: 600, started: 5), BrowserControl.Shell(id: b, pid: 600, started: 6),
                      BrowserControl.Shell(id: c, pid: 601, started: 7), BrowserControl.Shell(id: b, pid: 602, started: nil),
                      BrowserControl.Shell(id: c, pid: 600, started: nil)]
        let living = BrowserControl.living(shells, in: [ProcessEntry(pid: 600, parent: 1, group: 600, started: 5),
                                                        ProcessEntry(pid: 601, parent: 1, group: 601, started: 7, zombie: true)])
        check(living.map(\.id) == [a, c] && living.allSatisfy { $0.leader == 600 },
              "Only shells that still run count: not one whose number a later process has, one that exited, or one not listed")

        // A Hermes chat's commands run outside its shell, below Hermes's gateway, and carry their chat's pass instead.
        let h1 = UUID(), h2 = UUID()
        let passing = [BrowserControl.Shell(id: a, pid: 100, started: nil), BrowserControl.Shell(id: h1, pid: 200, started: nil, pass: "p1"),
                       BrowserControl.Shell(id: h2, pid: 400, started: nil, pass: "p2")]
        func route(_ pid: pid_t?, _ pass: String?, served: Bool = true, _ shells: [BrowserControl.Shell] = passing) -> BrowserControl.Route {
            BrowserControl.route(pid, pass: pass, served: served, shells: shells, table: table)
        }
        check(route(301, "p1") == .chat(h1) && route(301, "p2") == .chat(h2),
              "A process outside every chat, below Hermes's gateway, that carries a pass is the chat that was given it")
        check(route(301, "p1", served: false) == .none && route(301, "p2", served: false) == .none,
              "The same process with the same pass is no chat's when it is not below Hermes's gateway")
        check(route(nil, "p1") == .none && route(nil, "p1", served: false) == .none && route(nil, nil) == .none,
              "A process whose number cannot be read is no chat's, whatever pass it carries")
        check(route(102, "p2") == .chat(a) && route(201, "p2") == .chat(h1) && route(102, nil, served: false) == .chat(a),
              "A process below a chat's shell is that chat's by its parents, whatever pass it carries")
        check(route(301, "p3") == .none && route(301, nil) == .none && route(301, "") == .none,
              "A pass no chat was given, or none, is no chat's")
        check(route(301, "p1", passing + [BrowserControl.Shell(id: c, pid: 300, started: nil, pass: "p1")]) == .chat(c),
              "The process's own chat comes before the pass")
        check(route(301, "p1", passing + [BrowserControl.Shell(id: c, pid: 100, started: nil, pass: "p1")]) == .none
              && route(301, "p1", passing + [BrowserControl.Shell(id: h1, pid: 100, started: nil, pass: "p1")]) == .chat(h1),
              "A pass that two chats were given names neither of them")
        check(route(301, "p1", passing + [BrowserControl.Shell(id: c, pid: 999, started: nil, pass: "p1")]) == .chat(h1)
              && route(301, "p1", [BrowserControl.Shell(id: h1, pid: 999, started: nil, pass: "p1")]) == .none
              && route(301, "p1", [BrowserControl.Shell(id: h1, pid: 1, started: nil, pass: "p1")]) == .none,
              "A chat whose shell has gone, or that launchd stands for, is given nothing at its pass")

        // In the Chat view Hermes gives a session's commands the PATH of its gateway, with the script and the pass of the chat
        // that started it. The session the command says it is of names its own chat, whatever pass came along.
        func routed(_ pass: String?, _ session: String?, served: Bool = true, _ shells: [BrowserControl.Shell]) -> BrowserControl.Route {
            BrowserControl.route(301, pass: pass, session: session, served: served, shells: shells, table: table)
        }
        let sessions = [BrowserControl.Shell(id: h1, pid: 200, started: nil, pass: "p1", session: "local-1"),
                        BrowserControl.Shell(id: h2, pid: 400, started: nil, pass: "p2", session: "local-2")]
        check(routed("p1", "local-2", sessions) == .chat(h2) && routed("p1", "local-1", sessions) == .chat(h1) && routed(nil, "local-2", sessions) == .chat(h2),
              "A command of a session in the Chat view is its own chat's, also with the pass of the chat that started the gateway")
        check(routed("p1", "20261222_1", sessions) == .chat(h1) && routed("p1", "", sessions) == .chat(h1) && routed(nil, "20261222_1", sessions) == .none
              && routed("p2", "local-2", passing) == .chat(h2),
              "A session no chat has leaves the pass to say it, and says nothing by itself")
        check(routed("p1", "local-2", served: false, sessions) == .none && routed(nil, "local-9", sessions + [
                  BrowserControl.Shell(id: a, pid: 100, started: nil, session: "local-9"), BrowserControl.Shell(id: c, pid: 300, started: nil, session: "local-9")]) != .chat(a)
              && routed(nil, "local-2", [BrowserControl.Shell(id: h2, pid: 999, started: nil, session: "local-2")]) == .none,
              "Nor does a session count outside Hermes's gateway, where two chats have it, or once its chat's program has gone")
        let moved = [BrowserControl.Shell(id: h1, pid: 200, started: nil, pass: "p9", former: "p1"), BrowserControl.Shell(id: h2, pid: 400, started: nil, pass: "p2")]
        check(routed("p1", nil, moved) == .chat(h1) && routed("p9", nil, moved) == .chat(h1) && routed("p1", nil, served: false, moved) == .none
              && routed("p2", nil, [BrowserControl.Shell(id: h1, pid: 200, started: nil, pass: "p9", former: "p2"), moved[1]]) == .none,
              "A conversation that went on in the terminal is still its chat's by the pass it had in the Chat view, which its server in the gateway keeps")

        // Below Hermes's gateway: one of the process's parents is one, as far up as the table goes.
        let hermes = [
            ProcessEntry(pid: 1, parent: 0, group: 1),
            // launchd, osascript, the gateway, the shell its terminal tool runs, and the helper.
            ProcessEntry(pid: 700, parent: 1, group: 700), ProcessEntry(pid: 701, parent: 700, group: 700),
            ProcessEntry(pid: 702, parent: 701, group: 702), ProcessEntry(pid: 703, parent: 702, group: 703),
            // A process whose parent is not listed, one launchd took over, and one whose parent has exited.
            ProcessEntry(pid: 710, parent: 999, group: 710), ProcessEntry(pid: 711, parent: 1, group: 711),
            ProcessEntry(pid: 720, parent: 721, group: 720), ProcessEntry(pid: 721, parent: 701, group: 721, zombie: true),
            // A loop that no kernel makes.
            ProcessEntry(pid: 730, parent: 731, group: 730), ProcessEntry(pid: 731, parent: 730, group: 730),
        ]
        func served(_ pid: pid_t) -> Bool { BrowserControl.served(pid, table: hermes) { $0.pid == 701 } }
        check(served(703) && served(702), "A command the gateway ran, and what that command ran, are below the gateway")
        check(!served(701) && !served(700) && !served(1), "Not the gateway itself, what started it, or launchd")
        check(!served(710) && !served(711) && !served(720) && !served(999) && !served(730),
              "Nor a process whose parents cannot be followed up to the gateway: not listed, taken over by launchd, or a loop")
        check(!BrowserControl.served(703, table: hermes) { _ in false } && !BrowserControl.served(0, table: hermes) { _ in true },
              "Without a gateway nothing is below one")

        var pair: [Int32] = [0, 0]
        check(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 && BrowserControl.peer(of: pair[0]) == getpid(),
              "The process at the other end of a socket pair is this one")
        close(pair[0]); close(pair[1])
        var ends: [Int32] = [0, 0]
        check(pipe(&ends) == 0 && BrowserControl.peer(of: ends[0]) == nil && BrowserControl.peer(of: -1) == nil,
              "A pipe or no descriptor has no process at the other end")
        close(ends[0]); close(ends[1])
        check(BrowserControl.started(getpid(), before: mach_absolute_time()), "This process started before now")
        check(!BrowserControl.started(getpid(), before: 0), "A process that started after a connection came in did not make it")
        check(!BrowserControl.started(99_999_999, before: mach_absolute_time()), "A process that does not exist made no connection")
    }

    private static func controlWire() {
        func rejected(_ text: String) -> BrowserReply? {
            if case .failure(let rejection) = BrowserControl.parse(Data(text.utf8)) { return rejection.reply }
            return nil
        }
        func parsed(_ text: String) -> BrowserRequest? { try? BrowserControl.parse(Data(text.utf8)).get() }
        let request = BrowserRequest(id: 12, command: .fill, arguments: BrowserArguments(ref: "@e3", text: "Črna mapa 🙂", timeout: 2.5),
                                     client: "Codex")
        check(parsed(String(decoding: try! JSONEncoder().encode(request), as: UTF8.self)) == request,
              "A request as the helper encodes it comes back the same")
        check(parsed(#"{"id":3,"command":"status"}"#) == BrowserRequest(id: 3, command: .status),
              "A request without version, arguments or client gets their defaults")
        check(parsed(#"{"id":4,"command":"status","pass":"abc"}"#) == BrowserRequest(id: 4, command: .status, pass: "abc")
              && !String(decoding: try! JSONEncoder().encode(BrowserRequest(id: 1, command: .status)), as: UTF8.self).contains("pass"),
              "A request's pass is read, and a request without one says nothing of it")
        check(parsed(#"{"id":4,"command":"status","session":"local-1"}"#) == BrowserRequest(id: 4, command: .status, session: "local-1")
              && !String(decoding: try! JSONEncoder().encode(BrowserRequest(id: 1, command: .status)), as: UTF8.self).contains("session"),
              "So is the session of Hermes's that a command is of")
        check(parsed(#"{"command":"back","later":{"a":[1]},"arguments":{"ref":"e1","new":true}}"#)
                == BrowserRequest(id: 0, command: .back, arguments: BrowserArguments(ref: "e1")),
              "Fields this version does not know are ignored")
        for bad in ["{not json", "[1,2]", "\"status\"", "", "{\"id\":5,"] {
            let reply = rejected(bad)
            check(reply?.id == 0 && reply?.error == .badRequest && reply?.ok == false, "Malformed JSON gets badRequest with id 0: \(bad)")
        }
        let unknown = rejected(#"{"id":7,"command":"frobnicate\u0007"}"#)
        check(unknown?.id == 7 && unknown?.error == .badRequest && unknown?.text.contains("\"frobnicate\"") == true
                && unknown?.text.contains("snapshot") == true,
              "An unknown command keeps the request's id, is named without control characters, and the commands are listed")
        check(rejected(#"{"id":8}"#)?.error == .badRequest && rejected(#"{"id":8}"#)?.id == 8, "A request without a command is refused")
        let typed = rejected(#"{"id":9,"command":"click","arguments":{"x":"left"}}"#)
        check(typed?.id == 9 && typed?.error == .badRequest && typed?.text.contains("arguments.x") == true,
              "An argument of the wrong type is refused with the field's name")
        let other = rejected(#"{"version":2,"id":4,"command":"zoom","arguments":{"level":"x"}}"#)
        check(other?.id == 4 && other?.error == .version && other?.text.contains("version 2") == true,
              "A request of another protocol version is told so, whatever else it holds")
        let line = BrowserControl.encode(.success(1, "two\nlines \"quoted\" Črna"))
        check(line.last == 10 && line.filter { $0 == 10 }.count == 1, "A reply is one line, its own newline at the end")
        check((try? JSONDecoder().decode(BrowserReply.self, from: Data(line))) == .success(1, "two\nlines \"quoted\" Črna"),
              "A reply line decodes to the reply")
        let huge = BrowserControl.encode(.success(6, String(repeating: "x", count: BrowserWire.lineLimit)))
        let cut = try? JSONDecoder().decode(BrowserReply.self, from: Data(huge))
        check(huge.count < 1000 && cut?.id == 6 && cut?.error == .failed, "A reply too long for the wire says so instead")
    }

    private static func controlSocket(_ folder: URL) async throws {
        let path = folder.appendingPathComponent("b.sock")
        let fakes = ControlFakes()
        let control = fakes.control(path)
        let mask = umask(0o022)
        umask(mask)
        try control.start()
        let after = umask(mask)
        umask(after)
        check(after == mask, "Starting leaves the process's file mask as it was")
        var info = stat()
        check(lstat(path.path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK && info.st_uid == geteuid(),
              "The control's file is a socket of this user's")
        check(info.st_mode & 0o777 == 0o600, "Only this user can read or write the socket file (0600)")
        try control.start()
        check(lstat(path.path, &info) == 0, "Starting twice keeps the socket as it is")

        // This process is in no chat yet.
        guard let own = ControlStream.connect(path.path) else { return check(false, "A client connects to the control") }
        let notChat = await own.ask(controlLine(5, .status))
        check(notChat?.id == 5 && notChat?.error == .notChat && notChat?.text.contains("not part of a chat") == true,
              "A process outside every chat gets notChat")
        check(fakes.seen.isEmpty, "The hub never hears of a request from outside every chat")
        let me = UUID()
        fakes.leaders = [(me, getpid())]
        let served = await own.ask(controlLine(6, .status, client: "Claude Code"))
        check(served?.id == 6 && served?.ok == true && served?.text == "status for \(me)", "A process that is a chat's shell is that chat")
        check(fakes.seen.last?.chat == me && fakes.seen.last?.client == "Claude Code", "The hub gets the chat and the request as sent")
        let descriptors = ControlFiles.descriptors(at: path.path)
        check(descriptors.count >= 2 && descriptors.allSatisfy { fcntl($0, F_GETFD) & FD_CLOEXEC != 0 },
              "The listening socket and its connections are close-on-exec: a chat's shell inherits none of them")
        if getppid() > 1 {
            fakes.leaders = [(me, getppid())]
            check(await own.ask(controlLine(7, .status))?.text == "status for \(me)", "A process below a chat's shell is that chat")
        }
        fakes.leaders = []
        check(await own.ask(controlLine(8, .status))?.error == .notChat,
              "A chat that has gone gets no more answers on a connection it opened")
        own.close()

        // A Hermes chat's commands run outside its shell, below Hermes's gateway, with their chat's pass. Here this
        // process's parent stands for the gateway, and this process for a command the gateway ran.
        func sleeper() throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["60"]
            try process.run()
            return process
        }
        let shellA = try sleeper(), shellB = try sleeper()
        let hermes = UUID(), twin = UUID()
        let parent = getppid()
        fakes.gateway.set(parent)
        fakes.leaders = [(hermes, shellA.processIdentifier), (twin, shellB.processIdentifier)]
        fakes.passes = [hermes: "chat-pass", twin: "twin-pass"]
        guard let outside = ControlStream.connect(path.path) else { return check(false, "A client connects to the control") }
        if parent > 1 {
            let mine = await outside.ask(controlLine(9, .status, pass: "chat-pass")), theirs = await outside.ask(controlLine(10, .status, pass: "twin-pass"))
            check(mine?.text == "status for \(hermes)" && theirs?.text == "status for \(twin)",
                  "A process below Hermes's gateway that carries a living chat's pass is that chat, and two Hermes chats each have their own")
        }
        let another = await outside.ask(controlLine(11, .status, pass: "another")), passless = await outside.ask(controlLine(12, .status))
        check(another?.error == .notChat && passless?.error == .notChat, "With another pass or none the same process is in no chat")
        fakes.gateway.set(-1)
        check(await outside.ask(controlLine(13, .status, pass: "chat-pass"))?.error == .notChat,
              "A process with a chat's pass that is not below Hermes's gateway is in no chat")
        fakes.gateway.set(parent)
        fakes.leaders = [(me, getpid()), (hermes, shellA.processIdentifier)]
        check(await outside.ask(controlLine(14, .status, pass: "chat-pass"))?.text == "status for \(me)",
              "A process in a chat is that chat's, whatever pass it carries")
        fakes.leaders = [(hermes, shellA.processIdentifier)]
        shellA.terminate(); shellB.terminate()
        shellA.waitUntilExit(); shellB.waitUntilExit()
        check(await outside.ask(controlLine(15, .status, pass: "chat-pass"))?.error == .notChat,
              "A chat whose shell has ended is given nothing at its pass")
        check(!fakes.seen.contains { [11, 12, 13, 15].contains($0.id) }, "The hub hears of no request that is no chat's")
        outside.close()
        fakes.leaders = []
        fakes.passes = [:]
        fakes.gateway.set(-1)

        try await controlProcesses(path, fakes)

        // One request at a time per connection, in order, while other connections go on.
        fakes.leaders = [(me, getpid())]
        guard let first = ControlStream.connect(path.path), let second = ControlStream.connect(path.path) else {
            return check(false, "Two clients connect")
        }
        fakes.released = false
        check(await first.send(controlLine(31, .wait) + "\n" + controlLine(32, .status) + "\n"
                               + controlLine(33, .text, BrowserArguments(amount: 5)) + "\n"),
              "Three requests go out in one write")
        check(await until { fakes.waiting == 1 }, "The first request is with the hub")
        let quick = await second.ask(controlLine(41, .status))
        check(quick?.id == 41 && quick?.ok == true && fakes.waiting == 1, "Another connection is answered while a request on the first waits")
        check(!fakes.seen.contains { $0.id == 32 || $0.id == 33 }, "The next request on a connection waits for the reply before it")
        fakes.released = true
        var replies: [BrowserReply] = []
        for _ in 0 ..< 3 { if let reply = await first.reply() { replies.append(reply) } }
        check(replies.map(\.id) == [31, 32, 33] && replies[0].text == "waited", "Requests on one connection are answered in order")
        check(replies.last?.text == "xxxxx", "A reply carries its request's id even when the hub's does not")
        second.close()

        // Many requests in one go: the connection reads no more while one waits, and answers all in order.
        fakes.released = false
        let lines = (0 ..< 300).map { controlLine(2000 + $0, $0 == 0 ? .wait : .status) }.joined(separator: "\n") + "\n"
        let flood = Task { await first.send(lines) }
        check(await until { fakes.waiting == 1 }, "The first of many requests is with the hub")
        try? await Task.sleep(for: .milliseconds(100))
        check(!fakes.seen.contains { $0.id == 2001 }, "The others wait their turn")
        fakes.released = true
        // Read while the rest goes out: a client that reads nothing gets no more answers, and is read no further.
        var order: [Int] = []
        for _ in 0 ..< 300 { if let reply = await first.reply() { order.append(reply.id) } }
        check(await flood.value, "All of them go out")
        check(order == Array(2000 ..< 2300), "Every one of them is answered, in order")
        first.close()

        // Many connections at once.
        let together = 24
        let good = await withTaskGroup(of: Bool.self) { group in
            for client in 0 ..< together {
                group.addTask {
                    guard let stream = ControlStream.connect(path.path) else { return false }
                    defer { stream.close() }
                    for n in 0 ..< 5 {
                        let id = 10_000 + client * 10 + n
                        guard let reply = await stream.ask(controlLine(id, .snapshot)), reply.id == id, reply.ok else { return false }
                    }
                    return true
                }
            }
            var count = 0
            for await answered in group where answered { count += 1 }
            return count
        }
        check(good == together, "\(together) connections at once, five requests each, are all answered")

        // No more connections than the cap: one beyond it is closed as it comes, and a place that frees up is taken.
        check(await until { ControlFiles.descriptors(at: path.path).count == 1 }, "Connections whose clients left are closed")
        var held: [ControlStream] = []
        for n in 0 ..< BrowserControl.connections {
            guard let stream = ControlStream.connect(path.path), await stream.ask(controlLine(15_000 + n, .status))?.ok == true else { break }
            held.append(stream)
        }
        check(held.count == BrowserControl.connections, "\(BrowserControl.connections) connections are held at once")
        let beyond = ControlStream.connect(path.path)
        let shut = await beyond?.send(controlLine(15_999, .status) + "\n")
        let refusedOne = await beyond?.ended(within: .seconds(5)) ?? false
        check(shut != nil && refusedOne, "One more is closed without an answer")
        beyond?.close()
        held.removeLast().close()
        var taken = false
        for _ in 0 ..< 200 where !taken {
            if let stream = ControlStream.connect(path.path), await stream.ask(controlLine(15_998, .status))?.ok == true {
                taken = true
                held.append(stream)
            } else {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        check(taken, "Once a connection ends, a new one is served")
        for stream in held { stream.close() }
        // Every place is taken until the app has seen them go.
        check(await until { ControlFiles.descriptors(at: path.path).count == 1 }, "All of them are let go when their clients leave")

        // Bad lines.
        guard let odd = ControlStream.connect(path.path) else { return check(false, "A client connects") }
        let malformed = await odd.ask("{not json")
        check(malformed?.id == 0 && malformed?.error == .badRequest, "Malformed JSON gets badRequest with id 0")
        check(await odd.ask(controlLine(51, .status))?.id == 51, "The connection still works after a malformed request")
        check(await odd.ask(#"{"id":52,"command":"dance"}"#)?.error == .badRequest, "An unknown command gets badRequest")
        check(await odd.send("\n  \n\r\n" + controlLine(53, .status) + "\r\n"), "Blank lines and a CRLF line go out")
        let crlf = await odd.reply(), next = await odd.ask(controlLine(54, .status))
        check(crlf?.id == 53 && next?.id == 54, "Blank lines get no reply, and a line ending in CRLF is read")
        check(await odd.ask(#"{"version":9,"id":55,"command":"status"}"#)?.error == .version, "Another protocol version is refused")
        odd.close()

        // Lines at and over the limit.
        guard let big = ControlStream.connect(path.path) else { return check(false, "A client connects") }
        let head = controlLine(61, .status)
        let padded = String(head.dropLast()) + String(repeating: " ", count: BrowserWire.lineLimit - head.utf8.count) + "}"
        check(padded.utf8.count == BrowserWire.lineLimit, "The padded request is exactly as long as a line may be")
        check(await big.ask(padded)?.id == 61, "A request exactly as long as the limit is served")
        check(await big.ask(controlLine(62, .status))?.id == 62, "The connection goes on after it")
        check(await big.send([UInt8](repeating: 32, count: BrowserWire.lineLimit + 1)), "A line one byte too long goes out")
        let over = await big.reply()
        check(over?.id == 0 && over?.error == .badRequest && over?.text.contains("longer than") == true,
              "A line over the limit gets badRequest")
        check(await big.ended(), "The connection ends after a line over the limit")
        big.close()
        guard let busy = ControlStream.connect(path.path) else { return check(false, "A client connects") }
        fakes.released = false
        check(await busy.send(controlLine(71, .wait) + "\n"), "A slow request goes out")
        check(await until { fakes.waiting == 1 }, "It is with the hub")
        check(await busy.send([UInt8](repeating: 32, count: BrowserWire.lineLimit + 10)), "A line too long follows while it waits")
        fakes.released = true
        check(await busy.reply()?.text == "waited", "The request before a line over the limit is answered first")
        let refusal = await busy.reply(), gone = await busy.ended()
        check(refusal?.error == .badRequest && gone, "Then the long line is refused and the connection ends")
        busy.close()

        // A client that only shuts its sending side still gets its answer; one that goes cancels its request.
        guard let half = ControlStream.connect(path.path) else { return check(false, "A client connects") }
        check(await half.send(controlLine(81, .status)), "A request without a newline goes out")
        half.shutWriting()
        let last = await half.reply(), finished = await half.ended()
        check(last?.id == 81 && finished,
              "After the client shuts its side, a last request without a newline is answered and the connection ends")
        half.close()
        guard let leaving = ControlStream.connect(path.path) else { return check(false, "A client connects") }
        fakes.released = false
        fakes.cancelled = 0
        check(await leaving.send(controlLine(91, .wait) + "\n"), "A slow request goes out")
        check(await until { fakes.waiting == 1 }, "It is with the hub")
        leaving.close()
        check(await until { fakes.cancelled == 1 && fakes.waiting == 0 }, "The hub's work for a client that has gone is cancelled")

        // Stopping.
        fakes.released = false
        guard let open = ControlStream.connect(path.path) else { return check(false, "A client connects") }
        check(await open.send(controlLine(101, .wait) + "\n"), "A slow request goes out")
        check(await until { fakes.waiting == 1 }, "It is with the hub")
        fakes.cancelled = 0
        control.stop()
        check(lstat(path.path, &info) != 0 && errno == ENOENT, "Stopping removes the socket file")
        check(await open.ended(), "Stopping ends the connections")
        check(await until { fakes.cancelled == 1 }, "Stopping cancels the hub's work for them")
        check(ControlStream.connect(path.path) == nil, "Nothing connects once the control has stopped")
        check(await until { ControlFiles.descriptors(at: path.path).isEmpty }, "Stopping closes every descriptor of the socket")
        open.close()
        control.stop()
        try control.start()
        guard let again = ControlStream.connect(path.path) else { return check(false, "A client connects after a restart") }
        check(await again.ask(controlLine(111, .status))?.id == 111, "A stopped control starts again on the same path")
        again.close()
        control.stop()
        fakes.released = true
    }

    /// Chats as real process trees: `nc -U` a shell or two below the process that stands for the chat's shell.
    private static func controlProcesses(_ path: URL, _ fakes: ControlFakes) async throws {
        let near = try ControlShell(socket: path, depth: 1)
        defer { near.stop() }
        let far = try ControlShell(socket: path, depth: 2)
        defer { far.stop() }
        check(await until { near.depth == 1 && far.depth == 2 }, "nc runs one and two shells below the shells the checks started")
        let one = UUID(), two = UUID()
        fakes.leaders = []
        check(await far.stream.ask(controlLine(201, .status))?.error == .notChat, "A process tree outside every chat gets notChat")
        fakes.leaders = [(one, far.pid)]
        let served = await far.stream.ask(controlLine(202, .snapshot))
        check(served?.ok == true && served?.text == "snapshot for \(one)", "nc two shells below a chat's shell is answered as that chat")
        check(fakes.seen.last?.chat == one && fakes.seen.last?.id == 202, "The hub hears it as that chat's")
        check(await near.stream.ask(controlLine(203, .status))?.error == .notChat, "The other tree is still in no chat")
        fakes.leaders = [(one, far.pid), (two, near.pid)]
        let nearer = await near.stream.ask(controlLine(204, .status)), farther = await far.stream.ask(controlLine(205, .status))
        check(nearer?.text == "status for \(two)" && farther?.text == "status for \(one)", "Two chats' processes are told apart")
        fakes.leaders = [(two, near.pid)]
        check(await far.stream.ask(controlLine(206, .status))?.error == .notChat, "A chat that was closed no longer gets answers")
        fakes.leaders = []
    }

    private static func controlFiles(_ folder: URL) async throws {
        let fakes = ControlFakes()
        fakes.leaders = [(UUID(), getpid())]
        func refused(_ control: BrowserControl, _ expected: BrowserControlError) -> Bool {
            do { try control.start(); control.stop(); return false } catch { return error as? BrowserControlError == expected }
        }
        func answers(_ path: URL, _ id: Int) async -> Bool {
            guard let stream = ControlStream.connect(path.path) else { return false }
            defer { stream.close() }
            return await stream.ask(controlLine(id, .status))?.id == id
        }

        let stale = folder.appendingPathComponent("s.sock")
        check(ControlFiles.leaveStale(stale.path), "A socket that nobody listens on is left from an earlier run")
        let fresh = fakes.control(stale)
        try fresh.start()
        check(await answers(stale, 301), "A stale socket is replaced")

        check(refused(fakes.control(stale), .inUse(stale.path)), "A socket another control listens on is not taken over")
        check(await answers(stale, 302), "The control that has it goes on")

        let file = folder.appendingPathComponent("f.sock")
        try Data("keep".utf8).write(to: file)
        check(refused(fakes.control(file), .notSocket(file.path)), "A regular file in the way is refused")
        check((try? String(contentsOf: file, encoding: .utf8)) == "keep", "The file is left as it was")
        let link = folder.appendingPathComponent("l.sock")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: stale)
        check(refused(fakes.control(link), .notSocket(link.path)), "A symbolic link in the way is refused, even to a socket")
        check((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == stale.path, "The link is left as it was")
        let place = folder.appendingPathComponent("d.sock")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
        check(refused(fakes.control(place), .notSocket(place.path)), "A folder in the way is refused")

        let shared = folder.appendingPathComponent("shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: false)
        chmod(shared.path, 0o777)
        let exposed = shared.appendingPathComponent("x.sock")
        check(refused(fakes.control(exposed), .unsafeFolder(shared.path)), "A folder anyone can change files in is refused")
        chmod(shared.path, 0o1777)
        let sticky = fakes.control(exposed)
        try sticky.start()
        check(await answers(exposed, 303), "A folder where only a file's owner may remove it, as /tmp, is fine")
        sticky.stop()
        let long = folder.appendingPathComponent(String(repeating: "d", count: 110)).appendingPathComponent("b.sock")
        check(refused(fakes.control(long), .longPath(long.path)), "A path longer than a socket's address can hold is refused")
        let missing = folder.appendingPathComponent("nowhere").appendingPathComponent("b.sock")
        check(refused(fakes.control(missing), .system("stat", ENOENT)), "A folder that does not exist is refused")

        // Stopping removes the control's own file, and not one that took its place.
        let moved = folder.appendingPathComponent("m.sock")
        let mover = fakes.control(moved)
        try mover.start()
        unlink(moved.path)
        try Data("later".utf8).write(to: moved)
        mover.stop()
        check((try? String(contentsOf: moved, encoding: .utf8)) == "later", "Stopping leaves a file that came after the socket alone")
        fresh.stop()
        check(!FileManager.default.fileExists(atPath: stale.path), "Stopping removes the socket that replaced the stale one")

        // A control that goes away without being stopped cleans up after itself.
        let dropped = folder.appendingPathComponent("g.sock")
        try fakes.control(dropped).start()
        check(await until { !FileManager.default.fileExists(atPath: dropped.path) && ControlFiles.descriptors(at: dropped.path).isEmpty },
              "A control that is released stops: its file and its socket go")

        // With the app's own chats: shells that do not run stand for no chat.
        let chat = OpenChat.still(folder: folder.path, model: "m", phase: .ended(nil))
        let windowed = BrowserControl(socket: folder.appendingPathComponent("w.sock"), chats: { [chat] }) { request, _ in
            .success(request.id, "served")
        }
        try windowed.start()
        guard let stream = ControlStream.connect(windowed.socket.path) else { return check(false, "A client connects") }
        check(await stream.ask(controlLine(401, .status))?.error == .notChat, "A chat without a running shell owns no process")
        stream.close()
        windowed.stop()
    }
}

/// A request line as the helper sends it.
private func controlLine(_ id: Int, _ command: BrowserCommand, _ arguments: BrowserArguments = BrowserArguments(),
                         client: String? = "checks", pass: String? = nil) -> String {
    String(decoding: try! JSONEncoder().encode(BrowserRequest(id: id, command: command, arguments: arguments, client: client, pass: pass)),
           as: UTF8.self)
}

/// The hub as the checks need it: it says which chat asked, waits when told to, and notes being cancelled.
@MainActor private final class ControlFakes {
    var leaders: [(id: UUID, leader: pid_t)] = []
    var passes: [UUID: String] = [:]
    /// The process that stands for Hermes's gateway. Read off the main actor, as the control asks.
    let gateway = Shared<pid_t>(-1)
    var seen: [(id: Int, command: BrowserCommand, chat: UUID, client: String?)] = []
    var released = true
    var waiting = 0
    var cancelled = 0

    func control(_ socket: URL) -> BrowserControl {
        let gateway = gateway
        return BrowserControl(socket: socket, leaders: { [unowned self] in self.leaders }, passes: { [unowned self] in self.passes },
                              gateway: { $0.pid == gateway.get() }) { [unowned self] request, chat in
            self.seen.append((request.id, request.command, chat, request.client))
            switch request.command {
            case .wait:
                self.waiting += 1
                defer { self.waiting -= 1 }
                while !self.released {
                    if Task.isCancelled { self.cancelled += 1; return .failure(request.id, .timeout, "Cancelled.") }
                    try? await Task.sleep(for: .milliseconds(5))
                }
                return .success(request.id, "waited")
            case .text:
                // Not the request's id: the control puts that right.
                return .success(0, String(repeating: "x", count: request.arguments.amount ?? 0))
            default:
                return .success(request.id, "\(request.command.rawValue) for \(chat)")
            }
        }
    }
}

/// One end of a line-by-line conversation with the control: a connection, or the pipes of a process that has one.
/// Its calls wait on threads of their own. The concurrency pool has few, and the control's tasks need them.
private final class ControlStream: @unchecked Sendable {
    private let reading: Int32, writing: Int32
    private var owned: [Int32]
    private var buffer: [UInt8] = []

    init(reading: Int32, writing: Int32, owned: [Int32]) {
        self.reading = reading
        self.writing = writing
        self.owned = owned
    }
    deinit { close() }
    /// A connection to the socket at `path`, or nil when nothing listens there.
    static func connect(_ path: String) -> ControlStream? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        // The control may close first, and a write must then fail rather than end the checks.
        guard BrowserControl.noSignal(descriptor), BrowserControl.closeOnExec(descriptor) else { Darwin.close(descriptor); return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let done = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard done == 0 else { Darwin.close(descriptor); return nil }
        return ControlStream(reading: descriptor, writing: descriptor, owned: [descriptor])
    }

    func send(_ text: String) async -> Bool { await send(Array(text.utf8)) }
    func send(_ bytes: [UInt8]) async -> Bool { await Self.blocking { self.write(bytes) } }
    func reply(within limit: Duration = .seconds(10)) async -> BrowserReply? {
        let deadline = ContinuousClock.now + limit
        guard let line = await Self.blocking({ self.line(until: deadline) }) else { return nil }
        return try? JSONDecoder().decode(BrowserReply.self, from: Data(line.utf8))
    }
    func ask(_ line: String) async -> BrowserReply? {
        guard await send(line + "\n") else { return nil }
        return await reply()
    }
    /// Whether the other end closes within the time, whatever else still comes.
    func ended(within limit: Duration = .seconds(10)) async -> Bool {
        let deadline = ContinuousClock.now + limit
        return await Self.blocking {
            while true {
                guard let chunk = self.receive(until: deadline) else { return false }
                if chunk.isEmpty { return true }
                self.buffer += chunk
            }
        }
    }
    func shutWriting() { shutdown(writing, SHUT_WR) }
    func close() {
        for descriptor in owned { Darwin.close(descriptor) }
        owned = []
    }

    private static func blocking<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }
    private func write(_ bytes: [UInt8]) -> Bool {
        var done = 0
        while done < bytes.count {
            let count = bytes.withUnsafeBytes { Darwin.write(writing, $0.baseAddress! + done, $0.count - done) }
            if count > 0 { done += count } else if count < 0 && errno == EINTR { continue } else { return false }
        }
        return true
    }
    private func line(until deadline: ContinuousClock.Instant) -> String? {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[..<end], as: UTF8.self)
                buffer.removeSubrange(...end)
                return line
            }
            guard let chunk = receive(until: deadline), !chunk.isEmpty else { return nil }
            buffer += chunk
        }
    }
    /// What arrives before the deadline: nil at the deadline, empty at the end of the stream.
    private func receive(until deadline: ContinuousClock.Instant) -> [UInt8]? {
        while true {
            let left = deadline - ContinuousClock.now
            guard left > .zero else { return nil }
            var poller = pollfd(fd: reading, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, Int32(max(1, min(1000, left / .milliseconds(1)))))
            if ready < 0 && errno != EINTR { return [] }
            guard ready > 0 else { continue }
            var chunk = [UInt8](repeating: 0, count: 1 << 16)
            let count = Darwin.read(reading, &chunk, chunk.count)
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            return count > 0 ? Array(chunk.prefix(count)) : []
        }
    }
}

/// `/bin/sh` that runs `nc -U` on the control's socket `depth` shells down, as a chat's shell runs a harness that
/// runs the helper. `; :` after each command keeps a shell from replacing itself with it, so the tree is that deep.
@MainActor private final class ControlShell {
    private let process = Process()
    private let pipes = (input: Pipe(), output: Pipe())
    let stream: ControlStream
    var pid: pid_t { process.processIdentifier }

    init(socket: URL, depth: Int) throws {
        var script = #"/usr/bin/nc -U "$SHELLSTAR_CHECK_SOCKET"; :"#
        for _ in 1 ..< depth { script = "/bin/sh -c '\(script)'; :" }
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = ["PATH": "/usr/bin:/bin", "SHELLSTAR_CHECK_SOCKET": socket.path]
        process.standardInput = pipes.input
        process.standardOutput = pipes.output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let writing = pipes.input.fileHandleForWriting.fileDescriptor
        // nc may end first, and a write must then fail rather than end the checks.
        _ = fcntl(writing, F_SETNOSIGPIPE, 1)
        stream = ControlStream(reading: pipes.output.fileHandleForReading.fileDescriptor, writing: writing, owned: [])
    }
    /// The processes below the shell, by how far below.
    private var below: [pid_t: Int] {
        let table = ProcessTree.table().filter { !$0.zombie }
        var found: [pid_t: Int] = [pid: 0], grew = true
        while grew {
            grew = false
            for entry in table where found[entry.pid] == nil {
                if let level = found[entry.parent] { found[entry.pid] = level + 1; grew = true }
            }
        }
        return found
    }
    var depth: Int { below.values.max() ?? 0 }
    /// Ends the shell and what it started, which are this check's own processes.
    func stop() {
        for (pid, level) in below where level > 0 { kill(pid, SIGTERM) }
        process.terminate()
    }
}

/// What the checks look at on the disk and in the descriptor table.
private enum ControlFiles {
    /// This process's descriptors of Unix sockets whose own address is `path`: the listening socket and the
    /// connections it accepted.
    static func descriptors(at path: String) -> [Int32] {
        let pid = getpid()
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 32)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        guard filled > 0 else { return [] }
        var found: [Int32] = []
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        for item in list.prefix(Int(filled) / stride) where item.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            guard proc_pidfdinfo(pid, item.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_family == AF_UNIX, Int(info.psi.soi_kind) == SOCKINFO_UN else { continue }
            let own = withUnsafeBytes(of: &info.psi.soi_proto.pri_un.unsi_addr.ua_sun.sun_path) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            if own == path { found.append(item.proc_fd) }
        }
        return found
    }
    /// A socket file as a crashed app leaves it: bound, then closed without being removed.
    static func leaveStale(_ path: String) -> Bool {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let done = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        Darwin.close(descriptor)
        var info = stat()
        return done == 0 && lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK
    }
}
