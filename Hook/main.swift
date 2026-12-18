import Foundation

// `shellstar-hook`, what a chat's harness runs from the hooks the app gave it for that chat. It reads the harness's
// payload from standard input, keeps the little the app shows (see HookEvents) and hands that to the app's hook
// socket. A hook prints nothing a harness would act on and always ends well: a hook that failed would get in the way
// of the person's work, and the app missing one report is no harm. `key` is no hook: it prints the key, or fails.
//
//     shellstar-hook <harness> <event>    one of a harness's hooks or events
//     shellstar-hook statusline           Claude Code's status line: reports the tokens, then shows the person's own
//     shellstar-hook key                  the engine's key, from the app, for Claude Code's apiKeyHelper and the
//                                         providers the app gives other harnesses; it fails, and prints nothing,
//                                         when the app gives none
//     shellstar-hook --version

// A reader that has gone answers EPIPE instead of a signal that ends the helper.
signal(SIGPIPE, SIG_IGN)

let arguments = Array(CommandLine.arguments.dropFirst())
let environment = ProcessInfo.processInfo.environment

/// Everything on standard input, so that a harness that writes more than is kept never blocks on its pipe. Nil when it
/// was more than a payload can be.
func payload() -> Data? {
    var data = Data(), whole = true
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
        let count = read(0, &buffer, buffer.count)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { break }
        if data.count + count <= HookWire.inputLimit { data.append(buffer, count: count) } else { whole = false }
    }
    return whole ? data : nil
}

/// Hands the report to the app and waits a moment for it to take it: the app asks the system who sent it, which it
/// can only do while the sender is still there.
func send(_ report: HookReport) {
    guard let path = environment[HookWire.socketVariable], path.hasPrefix("/"),
          var line = try? JSONEncoder().encode(report), line.count < HookWire.lineLimit else { return }
    line.append(0x0A)
    var address = sockaddr_un()
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    let bytes = Array(path.utf8)
    guard bytes.count < capacity else { return }
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return }
    defer { close(descriptor) }
    var noSignal: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    // The app answers at once. One that does not is busy or gone, and the harness is not kept waiting for it.
    var wait = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes + [0]) }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else { return }
    let sent = line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
    guard sent == line.count else { return }
    var answer = [UInt8](repeating: 0, count: 8)
    _ = read(descriptor, &answer, answer.count)
}

/// Runs the person's own status line on the same input and shows what it prints, as Claude Code would have.
func theirs(_ input: Data, payload: [String: Any]) {
    guard let command = TheirStatusline.command(payload: payload, environment: environment, home: NSHomeDirectory()),
          // The app's own, should a settings file have been given it: it would run itself for ever.
          !command.contains("shellstar-hook"), !command.contains(HookWire.helperVariable) else { return }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    var values = environment
    for name in [HookWire.socketVariable, HookWire.helperVariable, HookPrint.keyVariable] { values[name] = nil }
    process.environment = values
    let feed = Pipe(), output = Pipe()
    process.standardInput = feed
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return }
    // Written from another thread: a status line that prints before it has read all its input would otherwise
    // wait on a full pipe while this waits on it.
    let writer = feed.fileHandleForWriting
    Thread {
        try? writer.write(contentsOf: input)
        try? writer.close()
    }.start()
    // Claude Code asks again after every reply. One that hangs is ended rather than holding up the next.
    let deadline = DispatchTime.now() + .seconds(10)
    let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: deadline, execute: stop)
    let printed = (try? output.fileHandleForReading.readToEnd()) ?? nil
    process.waitUntilExit()
    stop.cancel()
    if let printed, !printed.isEmpty { FileHandle.standardOutput.write(printed) }
}

switch arguments.first {
case "--version":
    print("shellstar-hook \(HookWire.version)")
case "statusline":
    let input = payload() ?? Data()
    let object = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
    if let report = HookEvents.report(harness: "claude", event: "statusline", payload: input) { send(report) }
    theirs(input, payload: object)
case "key" where arguments.count == 1:
    // The app answers only a process in one of its own chats on the custom endpoint or on oMLX, and this is one when
    // a harness runs it. The key goes to standard output, which only the harness that asked reads.
    guard let path = environment[HookWire.socketVariable], path.hasPrefix("/"),
          let key = HookAsk.key(socket: URL(fileURLWithPath: path)), !key.isEmpty else {
        FileHandle.standardError.write(Data("Shellstar gives the engine's key only to chats in its own window.\n".utf8))
        exit(1)
    }
    FileHandle.standardOutput.write(Data((key + "\n").utf8))
case let harness? where arguments.count == 2:
    // The chat's key for the fingerprints of its tool calls, where Notice Stuck Chats gave it one.
    let key = HookPrint.key(environment[HookPrint.keyVariable])
    if let input = payload(), let report = HookEvents.report(harness: harness, event: arguments[1], payload: input, key: key) { send(report) }
default:
    FileHandle.standardError.write(Data("usage: shellstar-hook <harness> <event> | statusline | key\n".utf8))
}
exit(0)
