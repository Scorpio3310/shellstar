import AppKit
import SwiftTerm

/// How a page on this Mac reached the chat's browser without the agent asking for it.
enum DevServerSource: Sendable, Equatable {
    /// The person clicked the link in the chat's terminal.
    case link
    /// A program printed it in the terminal, such as a dev server saying where it listens.
    case printed
    /// It was in other text in the terminal, such as a file shown or a sentence: only offered, never opened by itself.
    case mentioned
    /// A program opened it the way it would open a web browser (`BROWSER`, `shellstar-browser --browser`).
    case program
}

/// Finds addresses of pages on this Mac in what a chat's terminal shows, each once per chat.
///
/// SwiftTerm says which rows of the live screen changed in a frame (`rangeChanged`: rows counted from the top of
/// the live screen, inclusive; one past the last row after a full redraw; and, in a frame where nothing changed,
/// a row of the whole buffer, which is no screen row). Only those rows are read, with a few around them so that a
/// line that wraps across them is read whole.
@MainActor final class DevServerWatch {
    /// Addresses kept to tell new ones from old. The oldest are let go first.
    static let mostRemembered = 100
    /// Rows read at a time: a screen's worth. A larger change is read from its end, where output arrives.
    static let mostRows = 200
    /// Rows read above and below the changed ones, for a line that wraps across them.
    static let context = 3
    /// Characters of one line, its wrapped rows joined. No dev server prints its address further in.
    nonisolated static let mostLine = 2000
    nonisolated static let mostPerLine = 8

    /// How long an address stays on the screen before it counts. One that is being typed, in a program that draws
    /// its own caret, or drawn a piece at a time, has changed by then.
    static let settle: Duration = .milliseconds(400)
    /// Addresses waiting to settle at a time.
    static let mostPending = 32

    /// Whether to look at all: only while the browser and its dev-server setting are on. The checks set their own.
    var watching: @MainActor () -> Bool = { BrowserWiring.active?.devServers == true }
    private var order: [String] = []
    private var known: Set<String> = []
    /// The first row of a line with an address that the cursor was on, perhaps still being typed. It is read
    /// again once the cursor has left it.
    private var waiting: Int?
    /// Addresses seen and not settled yet, in the order they came: whether a line that held them announced a
    /// server, and when they were first seen.
    private var pending: [(key: String, url: URL, announced: Bool, seen: ContinuousClock.Instant)] = []
    private var settling: Task<Void, Never>?
    /// What the person typed and pasted in the chat lately, Delete applied, to tell their addresses from a program's.
    private var typing = ""
    /// Characters of the person's typing kept.
    static let mostTyped = 4000

    /// The person typed these characters in the chat's terminal, or pasted this text. An address of theirs that the
    /// program shows, as they type it or later in the conversation, is theirs: it is neither opened nor offered,
    /// whatever words are beside it, such as "open" in what they ask the agent.
    func typed(_ characters: String) {
        for scalar in characters.unicodeScalars {
            switch scalar.value {
            case 0x7F, 0x08:
                if !typing.isEmpty { typing.removeLast() }
            case 0xF700 ... 0xF8FF:
                // An arrow or another function key moves the caret: what follows may land anywhere in the line.
                typing.append(" ")
            case 0 ..< 0x20:
                typing.append(" ")
            default:
                typing.unicodeScalars.append(scalar)
            }
        }
        if typing.count > Self.mostTyped { typing.removeFirst(typing.count - Self.mostTyped) }
    }
    /// The addresses in the person's typing, by `key`.
    private func theirs() -> Set<String> {
        guard typing.contains("://") else { return [] }
        let words = typing.split(whereSeparator: \.isWhitespace).filter { $0.contains("://") }
        return Set(words.flatMap { Self.addresses(in: String($0)) }.map(Self.key))
    }

    /// Reads the rows that changed. Each address new to this chat that is still on the screen a moment later goes
    /// to `found`, with whether its line announces a server, as `Local:` or `Listening on` does.
    func watch(_ view: LocalProcessTerminalView, from start: Int, to end: Int, found: @escaping @MainActor (URL, Bool) -> Void) {
        guard watching() else { return }
        let now = ContinuousClock.now
        for line in lines(in: view, from: start, to: end) {
            let announced = Self.announces(line)
            for url in Self.addresses(in: line) {
                let key = Self.key(url)
                guard !known.contains(key) else { continue }
                if let index = pending.firstIndex(where: { $0.key == key }) {
                    pending[index].announced = pending[index].announced || announced
                } else if pending.count < Self.mostPending {
                    pending.append((key, url, announced, now))
                }
            }
        }
        schedule(view, found)
    }
    private func schedule(_ view: LocalProcessTerminalView, _ found: @escaping @MainActor (URL, Bool) -> Void) {
        guard settling == nil, let first = pending.map(\.seen).min() else { return }
        settling = Task { @MainActor [weak self, weak view] in
            try? await Task.sleep(until: first + Self.settle, clock: .continuous)
            guard let self else { return }
            self.settling = nil
            guard let view else { self.pending = []; return }
            self.settle(view, found)
        }
    }
    /// Gives the addresses that have waited long enough and are on the screen still, and lets go of the others.
    private func settle(_ view: LocalProcessTerminalView, _ found: @escaping @MainActor (URL, Bool) -> Void) {
        guard watching() else { pending = []; return }
        let now = ContinuousClock.now
        let ripe = pending.filter { now - $0.seen >= Self.settle }
        if !ripe.isEmpty {
            pending.removeAll { now - $0.seen >= Self.settle }
            let shown = Set(screen(view).flatMap(Self.addresses(in:)).map(Self.key))
            let kept = ripe.filter { shown.contains($0.key) }, typed = theirs()
            // The person's own addresses are remembered as shown, so that they are not found again either.
            for url in fresh(kept.map(\.url)) where !typed.contains(Self.key(url)) {
                found(url, kept.first { $0.key == Self.key(url) }?.announced ?? false)
            }
        }
        schedule(view, found)
    }
    /// The lines at the end of the buffer, the live screen and some above it, that may hold an address.
    private func screen(_ view: LocalProcessTerminalView) -> [String] {
        guard let place = view.terminalContentSnapshot(region: .rows(0 ..< 0)) else { return [] }
        let bottom = place.liveTopRow + place.dimensions.rows
        guard let copy = view.terminalContentSnapshot(region: .rows(max(0, bottom - Self.mostRows) ..< bottom)) else { return [] }
        return Self.join(copy.rows).map(\.text).filter { $0.contains("://") }
    }

    /// The beginnings of words with which a program says where it serves, beside its address: Vite's `Local:`,
    /// `Listening on`, `Server running at`, `ready on`, `Serving HTTP`. An address in a line without one, such as a
    /// file shown or a sentence, is only offered.
    nonisolated static let announcing = ["local", "loopback", "listen", "running", "ready", "serv", "available", "start",
                                         "preview", "open", "visit", "url", "address", "access"]
    /// Whether the words of a line, outside its addresses, announce a server.
    nonisolated static func announces(_ line: String) -> Bool {
        var outside = plain(line).lowercased()
        while let range = outside.range(of: #"https?://[^\s"'<>`]*"#, options: .regularExpression) {
            outside.replaceSubrange(range, with: " ")
        }
        let words = outside.split { !$0.isLetter }
        return words.contains { word in announcing.contains { word.hasPrefix($0) } }
    }

    /// The addresses on this Mac in the screen's lines `start` to `end` that this chat has not shown before, at once:
    /// `watch` is this, with the wait for each to settle.
    func fresh(in view: LocalProcessTerminalView, from start: Int, to end: Int) -> [URL] {
        guard watching() else { return [] }
        return fresh(lines(in: view, from: start, to: end).flatMap(Self.addresses(in:)))
    }
    /// The addresses among these that this chat has not given before, in order, each once. They are remembered.
    func fresh(_ found: [URL]) -> [URL] {
        var new: [URL] = []
        for url in found {
            let key = Self.key(url)
            guard known.insert(key).inserted else { continue }
            order.append(key)
            new.append(url)
        }
        if order.count > Self.mostRemembered {
            let old = order.count - Self.mostRemembered
            for key in order.prefix(old) { known.remove(key) }
            order.removeFirst(old)
        }
        return new
    }

    /// Nothing answered at the address: shown again, it counts as new.
    func forget(_ url: URL) {
        let key = Self.key(url)
        guard known.remove(key) != nil else { return }
        order.removeAll { $0 == key }
    }

    // MARK: The Chat view

    /// How much of each item of the conversation has been read, by its id.
    private var read: [String: Int] = [:]
    /// The addresses on this Mac that the newest turn of a conversation in the Chat view has shown since the last look,
    /// as `watch` finds them on a terminal's screen: a command's output may announce a server, the model's words only
    /// name one, and the person's own addresses are theirs.
    func fresh(in turn: ChatTurn) -> [(url: URL, announced: Bool)] {
        guard watching() else { return [] }
        var found: [(url: URL, announced: Bool)] = []
        for item in turn.items {
            let text: String, output: Bool
            switch item.content {
            case .user(let message):
                if read.updateValue(message.text.utf8.count, forKey: item.id) == nil { typed(" " + message.text + " ") }
                continue
            // Whole: a piece may end in the middle of an address.
            case .assistant(let said) where !said.streaming: (text, output) = (said.text, false)
            case .tool(let call) where call.kind == .execute: (text, output) = (call.output, true)
            default: continue
            }
            let size = text.utf8.count
            guard read[item.id] != size else { continue }
            read[item.id] = size
            guard text.contains("://") else { continue }
            for line in text.suffix(Self.mostRead).split(whereSeparator: \.isNewline) where line.contains("://") {
                let line = String(line.prefix(Self.mostLine)), announced = output && Self.announces(line)
                found += Self.addresses(in: line).map { ($0, announced) }
            }
        }
        guard !found.isEmpty else { return [] }
        let theirs = theirs()
        return fresh(found.map(\.url)).filter { !theirs.contains(Self.key($0)) }.map { url in
            (url, found.contains { $0.announced && Self.key($0.url) == Self.key(url) })
        }
    }
    /// Characters read of an output, from its end.
    nonisolated static let mostRead = 200_000

    /// The text of the lines that rows `start` to `end` of the live screen belong to, a row that wraps joined to
    /// the next, and only those that may hold an address. The line the cursor is on waits until it has left.
    func lines(in view: LocalProcessTerminalView, from start: Int, to end: Int) -> [String] {
        // A copy without rows says where the live screen begins in the buffer, and where the cursor is.
        guard let place = view.terminalContentSnapshot(region: .rows(0 ..< 0)) else { return [] }
        let top = place.liveTopRow, cursor = place.cursorRow
        let first = max(0, start), last = min(place.dimensions.rows - 1, end)
        var wanted: [ClosedRange<Int>] = []
        if first <= last { wanted.append(top + max(first, last - Self.mostRows + 1) ... top + last) }
        if let waiting, !wanted.contains(where: { $0.contains(waiting) }) { wanted.append(waiting ... waiting) }
        waiting = nil
        var texts: [String] = []
        for range in wanted {
            let around = (range.lowerBound - Self.context) ..< (range.upperBound + Self.context + 1)
            guard let copy = view.terminalContentSnapshot(region: .rows(around)) else { continue }
            for line in Self.join(copy.rows) where line.rows.overlaps(range) && line.text.contains("://") {
                if line.rows.contains(cursor) {
                    waiting = line.rows.lowerBound
                } else {
                    texts.append(line.text)
                }
            }
        }
        return texts
    }

    /// One line as a program wrote it: the screen rows it took, and their text.
    struct Line: Equatable {
        let rows: ClosedRange<Int>
        let text: String
    }
    /// The rows as lines: a row that is the soft-wrapped continuation of the row before it joins that row.
    nonisolated static func join(_ rows: [TerminalContentRowSnapshot]) -> [Line] {
        var lines: [Line] = []
        var first = 0, last = Int.min, text = "", count = 0, blank = true
        func close() { if last != Int.min { lines.append(Line(rows: first ... last, text: text)) } }
        for row in rows {
            let piece = row.text
            if row.isWrapped, last != Int.min, row.absoluteRow == last + 1 {
                if count < mostLine {
                    // A row that ended in blank cells ended a word too: the next row does not continue it.
                    let joined = (blank ? " " : "") + piece
                    text += joined.prefix(mostLine - count)
                    count += joined.count
                }
            } else {
                close()
                first = row.absoluteRow
                text = String(piece.prefix(mostLine))
                count = piece.count
            }
            last = row.absoluteRow
            blank = row.cells.last?.isBlank ?? true
        }
        close()
        return lines
    }

    // MARK: Addresses

    /// The addresses of pages on this Mac in a line of text, in order: `http://` and `https://` with or without a
    /// port and path, without the punctuation, quotes and brackets around them or escape sequences inside them.
    nonisolated static func addresses(in line: String) -> [URL] {
        guard line.contains("://") else { return [] }
        let text = Array(plain(line).unicodeScalars)
        var found: [URL] = [], index = 0
        while index < text.count, found.count < mostPerLine {
            guard let (start, body) = scheme(in: text, at: index) else { break }
            var end = body
            while end < text.count, allowed(text[end]) { end += 1 }
            index = end
            // An address that a program cut short to fit, as a harness's status line does with the prompt: what is
            // left of it, such as `http://127.0.0.1:528`, is another address.
            if end < text.count, text[end] == "\u{2026}" { continue }
            let candidate = trimmed(String(String.UnicodeScalarView(text[start ..< end])))
            guard candidate.utf8.count <= 2048, let url = URL(string: candidate), url.host(percentEncoded: true)?.isEmpty == false,
                  let page = page(url) else { continue }
            found.append(page)
        }
        return found
    }
    /// The next `http://` or `https://` from `index` that does not end a longer word, and where its address begins.
    private nonisolated static func scheme(in text: [Unicode.Scalar], at index: Int) -> (Int, Int)? {
        var at = index
        while at + 7 <= text.count {
            defer { at += 1 }
            guard text[at] == "h" || text[at] == "H" else { continue }
            if at > 0, text[at - 1].properties.isAlphabetic || ("0" ... "9").contains(text[at - 1]) { continue }
            let word = String(String.UnicodeScalarView(text[at ..< min(text.count, at + 8)])).lowercased()
            if word.hasPrefix("http://") { return (at, at + 7) }
            if word.hasPrefix("https://") { return (at, at + 8) }
        }
        return nil
    }
    /// The characters an address printed in a terminal is made of. A space, a quote, a bracket of the kind that is
    /// never in a URL, a box-drawing line or any other character that is not plain ASCII ends it.
    private nonisolated static func allowed(_ scalar: Unicode.Scalar) -> Bool {
        (0x21 ... 0x7E).contains(scalar.value) && !"<>\"'`{}|\\^".unicodeScalars.contains(scalar)
    }
    /// An address without what closes the sentence around it: a full stop, a comma, a closing bracket that has no
    /// opening one in the address.
    private nonisolated static func trimmed(_ candidate: String) -> String {
        var text = candidate
        while let last = text.last {
            if ".,;:!?*".contains(last) {
                text.removeLast()
            } else if last == ")", text.count(where: { $0 == ")" }) > text.count(where: { $0 == "(" }) {
                text.removeLast()
            } else if last == "]", text.count(where: { $0 == "]" }) > text.count(where: { $0 == "[" }) {
                text.removeLast()
            } else {
                break
            }
        }
        return text
    }
    /// The text without terminal escape sequences, and with other control characters as spaces. Text read from
    /// the screen has none; a program's raw output has them, such as a colour in the middle of an address.
    nonisolated static func plain(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F ... 0x9F).contains($0.value) }) else { return text }
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView(), index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            guard scalar == "\u{1B}" || scalar == "\u{9B}" else {
                out.append(scalar.value < 0x20 || (0x7F ... 0x9F).contains(scalar.value) ? " " : scalar)
                continue
            }
            let kind: Unicode.Scalar = scalar == "\u{9B}" ? "[" : (index < scalars.count ? scalars[index] : " ")
            if scalar == "\u{1B}" { index += 1 }
            switch kind {
            case "[":
                // Parameters and intermediates, then one final character.
                while index < scalars.count, (0x20 ... 0x3F).contains(scalars[index].value) { index += 1 }
                if index < scalars.count { index += 1 }
            case "]", "P", "_", "^", "X":
                // A string up to BEL or ESC \.
                while index < scalars.count, scalars[index] != "\u{07}", scalars[index] != "\u{9C}" {
                    if scalars[index] == "\u{1B}" { index += 1; break }
                    index += 1
                }
                if index < scalars.count, scalars[index] == "\u{07}" || scalars[index] == "\u{9C}" || scalars[index] == "\\" { index += 1 }
            default:
                // A character set and the like: ESC, an intermediate such as "(", and one more character.
                if (0x20 ... 0x2F).contains(kind.value), index < scalars.count { index += 1 }
            }
        }
        return String(out)
    }

    /// The address to open for a page on this Mac, or nil for any other: http or https to loopback, `localhost`,
    /// `*.localhost` or a `*.test` of this Mac, by the browser policy's own reading of the host. A server that listens on every
    /// address prints `0.0.0.0` or `[::]`; the Mac's own loopback address reaches it, so that is what opens.
    nonisolated static func page(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              case .web(let host, _) = BrowserPolicy.Address(url) else { return nil }
        if host.loopback { return url }
        let loopback: String
        switch host {
        case .ipv4(0): loopback = "127.0.0.1"
        case .ipv6(let pieces) where pieces.allSatisfy({ $0 == 0 }): loopback = "[::1]"
        default: return nil
        }
        let text = url.absoluteString
        guard let mark = text.range(of: "://") else { return nil }
        let rest = text[mark.upperBound...]
        let close = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
        var authority = rest[..<close]
        if let at = authority.lastIndex(of: "@") { authority = authority[authority.index(after: at)...] }
        let port: Substring
        if authority.hasPrefix("[") {
            port = authority.firstIndex(of: "]").map { authority[authority.index(after: $0)...] } ?? ""
        } else {
            port = authority.firstIndex(of: ":").map { authority[$0...] } ?? ""
        }
        guard let moved = URL(string: scheme + "://" + loopback + port + rest[close...]),
              case .web(let now, _) = BrowserPolicy.Address(moved), now.loopback else { return nil }
        return moved
    }
    /// What tells two addresses apart: the same page with or without a trailing `/`, or with its host in capitals,
    /// is one.
    nonisolated static func key(_ url: URL) -> String {
        var path = url.path(percentEncoded: true)
        while path.hasSuffix("/") { path.removeLast() }
        let site = BrowserPolicy.site(url) ?? url.host(percentEncoded: true)?.lowercased() ?? ""
        return (url.scheme?.lowercased() ?? "") + "://" + site + path
            + (url.query(percentEncoded: true).map { "?" + $0 } ?? "") + (url.fragment(percentEncoded: true).map { "#" + $0 } ?? "")
    }
    /// The port an address of this Mac is on, the scheme's own when it names none.
    nonisolated static func port(of url: URL) -> Int? {
        guard let scheme = url.scheme?.lowercased(), case .web(_, let port) = BrowserPolicy.Address(url) else { return nil }
        return port ?? (scheme == "https" ? 443 : 80)
    }
    /// The server an address is on: scheme, host and port, with `localhost`, `127.0.0.1` and `[::1]` as one, since a
    /// dev server answers on them alike and prints more than one of them.
    nonisolated static func server(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), case .web(let host, let port) = BrowserPolicy.Address(url) else { return nil }
        let name: String
        switch host {
        case .name("localhost"), .ipv4(0x7F00_0001), .ipv6([0, 0, 0, 0, 0, 0, 0, 1]): name = "loopback"
        default: name = host.text
        }
        return "\(scheme)://\(name):\(port ?? (scheme == "https" ? 443 : 80))"
    }
}

// MARK: - Whether a server is there

extension DevServerWatch {
    /// Whether something on this Mac takes connections at the address. Nothing is asked of it.
    nonisolated static func answers(_ url: URL) async -> Bool {
        guard let host = url.host(percentEncoded: false)?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), let port = port(of: url) else { return false }
        return await withCheckedContinuation { done in
            // Off the main actor: a name may have to be looked up.
            DispatchQueue.global(qos: .utility).async { done.resume(returning: connects(host, port)) }
        }
    }
    private nonisolated static func connects(_ host: String, _ port: Int) -> Bool {
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host, String(port), &hints, &list) == 0 else { return false }
        defer { freeaddrinfo(list) }
        var next = list
        while let entry = next?.pointee {
            next = entry.ai_next
            let fd = socket(entry.ai_family, entry.ai_socktype, entry.ai_protocol)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            if connect(fd, entry.ai_addr, entry.ai_addrlen) == 0 { return true }
            guard errno == EINPROGRESS else { continue }
            var ready = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0), failure: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
            guard poll(&ready, 1, 500) == 1, getsockopt(fd, SOL_SOCKET, SO_ERROR, &failure, &size) == 0, failure == 0 else { continue }
            return true
        }
        return false
    }
}

extension OpenChat {
    /// In the Chat view there is no terminal's screen to read: the conversation shows what its commands print.
    func announceServers() {
        guard let turn = conversation?.transcript.turns.last else { return }
        for (url, announced) in servers.fresh(in: turn) { _ = devServer(self, url, announced ? .printed : .mentioned) }
    }
}
