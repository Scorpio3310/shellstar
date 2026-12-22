import Foundation

/// The helper's own name and version.
enum HelperInfo {
    static let name = "shellstar-browser"
    /// The version of the app this helper is inside (`Shellstar.app/Contents/Helpers/shellstar-browser` reads
    /// `Contents/Info.plist`), or "dev" for a copy built on its own.
    static let version: String = version(executable: executablePath())

    static func version(executable: String?) -> String {
        guard let executable else { return "dev" }
        let helpers = URL(fileURLWithPath: executable).deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        guard helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents",
              let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = plist["CFBundleShortVersionString"] as? String, !version.isEmpty
        else { return "dev" }
        return version
    }

    /// This program's file, with links resolved: a link on the PATH still finds the app it points into.
    static func executablePath() -> String? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }
}

/// Why a request did not get a reply from the app.
enum LinkFailure: Error, Equatable, Sendable {
    /// Nothing listens at the socket. The detail is for standard error, not for the model.
    case unreachable(String)
    /// Another user's process listens there.
    case foreign
    /// The connection ended before a whole reply came.
    case dropped
    case timedOut(Double)
    /// A reply that is not one this helper can read.
    case unreadable(String)
    /// The request is longer than a line may be.
    case tooLong
    case cancelled

    static let unreachableText = "Shellstar's browser is not reachable. It works in chats started from Shellstar's window."

    /// Words for the model, which acts on them.
    var text: String {
        switch self {
        case .unreachable: Self.unreachableText
        case .foreign: "The browser's socket belongs to another user, so shellstar-browser does not use it."
        case .dropped: "Shellstar's browser closed the connection before it answered. Try again; if it keeps failing, ask the person."
        case .timedOut(let seconds): "Shellstar's browser did not answer within \(Int(seconds)) seconds."
        case .unreadable: "Shellstar's browser answered in a way this helper cannot read. The app and shellstar-browser may be of different versions: start the chat again from Shellstar."
        case .tooLong: "The request is too long to send. Send less text at a time."
        case .cancelled: "Cancelled."
        }
    }
    /// What goes to standard error besides the words for the model.
    var detail: String? {
        switch self {
        case .unreachable(let detail), .unreadable(let detail): detail
        default: nil
        }
    }
}

/// The helper's end of the app's socket: one connection per request, one line each way. A connection per
/// request means that the app may restart between two calls of a long MCP session and nothing has to notice.
struct BrowserLink: Sendable {
    /// The socket's absolute path.
    let socket: String
    /// The pass every request carries, from `SHELLSTAR_BROWSER_PASS`. Hermes Agent's chats give their commands one:
    /// those run outside the chat's shell, where the app cannot see which chat they belong to.
    let pass: String?
    /// The session of Hermes Agent's that this command is of, from `HERMES_SESSION_ID`.
    let session: String?
    /// The longest a reply can take: an approval waits up to two minutes, and the page loads after it.
    static let patience: Double = 200
    /// The most bytes `sun_path` takes, its closing zero included.
    private static let capacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path)

    init(socket: String, environment: [String: String] = [:]) {
        self.socket = socket
        pass = environment[BrowserWire.passVariable].flatMap { $0.isEmpty ? nil : $0 }
        session = environment[BrowserWire.sessionVariable].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `--socket`, else `SHELLSTAR_BROWSER_SOCKET`, else `browser.sock` in Shellstar's settings folder.
    static func socketPath(option: String?, environment: [String: String], directory: String) -> String {
        func absolute(_ path: String) -> String {
            let expanded = (path as NSString).expandingTildeInPath
            let full = expanded.hasPrefix("/") ? expanded : directory + "/" + expanded
            return (full as NSString).standardizingPath
        }
        if let option, !option.isEmpty { return absolute(option) }
        if let named = environment[BrowserWire.socketVariable], !named.isEmpty { return absolute(named) }
        let folder: String
        if let config = environment["SHELLSTAR_CONFIG_DIR"], !config.isEmpty {
            folder = config
        } else {
            let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
            folder = home + "/.config/shellstar"
        }
        return absolute(folder + "/" + BrowserWire.socketName)
    }

    /// Sends one request and waits for its reply. `cancelled` is asked a few times a second while it waits.
    func send(_ request: BrowserRequest, patience: Double = BrowserLink.patience,
              cancelled: @Sendable () -> Bool = { false }) -> Result<BrowserReply, LinkFailure> {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var request = request
        if request.pass == nil { request.pass = pass }
        if request.session == nil { request.session = session }
        guard var line = try? encoder.encode(request) else { return .failure(.tooLong) }
        line.append(0x0A)
        guard line.count <= BrowserWire.lineLimit else { return .failure(.tooLong) }
        let descriptor: Int32
        switch connect() {
        case .success(let opened): descriptor = opened
        case .failure(let failure): return .failure(failure)
        }
        defer { close(descriptor) }
        if let failure = write(line, to: descriptor) { return .failure(failure) }
        let answer: Data
        switch readLine(from: descriptor, patience: patience, cancelled: cancelled) {
        case .success(let data): answer = data
        case .failure(let failure): return .failure(failure)
        }
        return Self.reply(from: answer, to: request.id)
    }

    /// The reply in a line from the app. One from a newer app with a failure this helper does not know is
    /// still read for its words.
    static func reply(from line: Data, to id: Int) -> Result<BrowserReply, LinkFailure> {
        struct Loose: Decodable {
            let id: Int
            let ok: Bool
            let text: String
        }
        let decoder = JSONDecoder()
        let reply: BrowserReply
        if let exact = try? decoder.decode(BrowserReply.self, from: line) {
            reply = exact
        } else if let loose = try? decoder.decode(Loose.self, from: line) {
            reply = loose.ok ? .success(loose.id, loose.text) : .failure(loose.id, .failed, loose.text)
        } else {
            return .failure(.unreadable("The reply is not JSON this helper knows: " + String(decoding: line.prefix(200), as: UTF8.self)))
        }
        guard reply.id == id else { return .failure(.unreadable("The reply is for request \(reply.id), not \(id).")) }
        return .success(reply)
    }

    private func connect() -> Result<Int32, LinkFailure> {
        var name = socket
        if name.utf8.count >= Self.capacity {
            // A path longer than an address can hold is reached by its name from inside its folder. Every
            // request of this process goes to the same socket, so it is always the same folder.
            let folder = (socket as NSString).deletingLastPathComponent
            name = (socket as NSString).lastPathComponent
            guard name.utf8.count < Self.capacity else { return .failure(.unreachable("The socket's name is too long: \(socket)")) }
            guard chdir(folder) == 0 else { return .failure(.unreachable("No folder \(folder): \(String(cString: strerror(errno)))")) }
        }
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return .failure(.unreachable("socket(): \(String(cString: strerror(errno)))")) }
        var on: Int32 = 1
        // A write after the app has gone answers EPIPE instead of ending the helper.
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // A request is a line of at most a few megabytes, and the app reads every line it is sent.
        var limit = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(name.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
        }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard status == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            return .failure(.unreachable("\(socket): \(reason)"))
        }
        // The socket is in this user's folder, but a request can carry what a person typed: it goes to
        // a process of this user only.
        var user: uid_t = 0, group: gid_t = 0
        guard getpeereid(descriptor, &user, &group) == 0, user == geteuid() else {
            close(descriptor)
            return .failure(.foreign)
        }
        return .success(descriptor)
    }

    private func write(_ data: Data, to descriptor: Int32) -> LinkFailure? {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + offset, data.count - offset) }
            if written < 0 {
                if errno == EINTR { continue }
                return .dropped
            }
            offset += written
        }
        return nil
    }

    private func readLine(from descriptor: Int32, patience: Double, cancelled: () -> Bool) -> Result<Data, LinkFailure> {
        let deadline = Date().addingTimeInterval(patience)
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            if cancelled() { return .failure(.cancelled) }
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { return .failure(.timedOut(patience)) }
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            // Short turns, so that a cancellation is noticed soon.
            let ready = poll(&poller, 1, Int32(min(left, 0.2) * 1000) + 1)
            if ready < 0 {
                if errno == EINTR { continue }
                return .failure(.dropped)
            }
            if ready == 0 { continue }
            let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress!, $0.count) }
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                return .failure(.dropped)
            }
            if count == 0 { return .failure(.dropped) }
            if let end = chunk[0..<count].firstIndex(of: 0x0A) {
                line.append(contentsOf: chunk[0..<end])
                if line.last == 0x0D { line.removeLast() }
                return .success(line)
            }
            line.append(contentsOf: chunk[0..<count])
            if line.count > BrowserWire.lineLimit { return .failure(.unreadable("The reply is longer than \(BrowserWire.lineLimit) bytes.")) }
        }
    }
}

/// The screenshot the app wrote for a reply: read once, then removed, as the MCP server hands it on as bytes.
enum Screenshot {
    /// No picture of a page is larger. Beyond it the file is left alone.
    static let limit = 48 << 20
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    struct Problem: Error, Equatable {
        let words: String
    }

    /// The PNG's bytes, after which the file is gone. Only a regular file of this user that is a PNG is read
    /// and removed: the path comes from the app, and nothing else may be taken for a screenshot.
    static func take(_ path: String) -> Result<Data, Problem> {
        var info = stat()
        guard lstat(path, &info) == 0 else { return .failure(Problem(words: "The screenshot file is missing: \(path)")) }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid() else {
            return .failure(Problem(words: "The screenshot is not a file of this user: \(path)"))
        }
        guard info.st_size <= limit else { return .failure(Problem(words: "The screenshot is too large to send (\(info.st_size >> 20) MB): \(path)")) }
        guard let data = FileManager.default.contents(atPath: path) else { return .failure(Problem(words: "The screenshot cannot be read: \(path)")) }
        guard data.starts(with: signature) else { return .failure(Problem(words: "The screenshot is not a PNG: \(path)")) }
        unlink(path)
        return .success(data)
    }
}
