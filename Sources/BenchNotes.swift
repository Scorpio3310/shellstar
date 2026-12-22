import Foundation

/// What a run left that its figures don't say: what it changed, what the hidden tests printed, and what its model wrote last.
/// Each run has a small private file of its own beside its result, `<result>.runs/`: the result itself is read whole as the
/// window opens and written whole after every run, and the run's folder, which holds all of this, goes after a week. No
/// export carries any of it: of the person's own tasks it is their code.
struct BenchNotes: Equatable, Sendable, Codable {
    /// The change as git says it, whole or its first `mostChange` bytes. Empty where the run changed nothing, nil without git.
    var change: String?
    /// How many bytes the whole change has, where `change` is only its beginning.
    var changeBytes: Int?
    /// The end of what the hidden tests printed, for a run that did not pass. How each test ended is in the result.
    var output: String?
    /// The end of what the model wrote last, and whether that was its thinking. Nil where the harness's stream does not say it.
    var words: String?
    var thinking: Bool?

    static let mostChange = 64 << 10
    static let mostOutput = 8 << 10
    static let mostWords = 1000

    init(change: String? = nil, output: String? = nil, words: String? = nil, thinking: Bool? = nil) {
        if let change {
            let (text, whole) = Self.head(change)
            self.change = text
            changeBytes = whole
        }
        self.output = output.map { Self.tail($0) }
        self.words = words
        self.thinking = words == nil ? nil : thinking
    }

    /// The beginning of a text, at most so many bytes and up to a line's end where there is one; and how many bytes the
    /// whole has, where that is more.
    static func head(_ text: String, _ most: Int = mostChange) -> (text: String, whole: Int?) {
        let bytes = Array(text.utf8)
        guard bytes.count > most else { return (text, nil) }
        var end = bytes[..<most].lastIndex(of: 10).map { $0 + 1 } ?? most
        while end > 0, end < bytes.count, bytes[end] & 0xC0 == 0x80 { end -= 1 }
        return (String(decoding: bytes[..<end], as: UTF8.self), bytes.count)
    }
    /// The end of a text, at most so many bytes, from a line's start where there is one.
    static func tail(_ text: String, _ most: Int = mostOutput) -> String {
        let bytes = Array(text.utf8)
        guard bytes.count > most else { return text }
        let from = bytes.count - most
        var start = bytes[from...].firstIndex(of: 10).map { $0 + 1 } ?? from
        if start == bytes.count { start = from }
        while start < bytes.count, bytes[start] & 0xC0 == 0x80 { start += 1 }
        return String(decoding: bytes[start...], as: UTF8.self)
    }
    /// What the tests printed, from the verifier's log, without the verdict at its end where the result has it test by test.
    static func output(_ log: String, verdict: BenchVerdict) -> String {
        guard verdict.results != nil, let range = log.range(of: "\n--- verdict ---\n", options: .backwards) else { return log }
        return String(log[..<range.lowerBound])
    }
}

extension BenchArchive {
    /// Where the notes of a result's runs are.
    func notes(_ id: String) -> URL { folder.appendingPathComponent(id + ".runs") }
    /// A run's file: its cell and its own word, by which a run made again after a setup problem is another.
    private func note(_ run: BenchRun, in id: String) -> URL? {
        let name = "\(run.task)-\(run.harness)-\(run.repeat)-\(run.nonce)"
        guard Self.valid(id), Self.valid(name) else { return nil }
        return notes(id).appendingPathComponent(name + ".json")
    }
    /// Writes a run's notes. One that can't be written is not kept, and the benchmark goes on.
    func keep(_ notes: BenchNotes, of run: BenchRun, in id: String) {
        guard let url = note(run, in: id), let data = try? Self.encoder.encode(notes) else { return }
        try? fm.createDirectory(at: self.notes(id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    /// A run's notes. Nil for a run from before there were any, whose result says less for it.
    func notes(of run: BenchRun, in id: String) -> BenchNotes? {
        guard let url = note(run, in: id), let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(BenchNotes.self, from: data)
    }
    /// Deletes what every result's runs of a task left: a task of the person's own that they delete takes its code along.
    func forget(task: String) {
        guard BenchOwn.valid(task) else { return }
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".runs") {
            let runs = folder.appendingPathComponent(name)
            for file in (try? fm.contentsOfDirectory(atPath: runs.path)) ?? [] where file.hasPrefix(task + "-") {
                try? fm.removeItem(at: runs.appendingPathComponent(file))
            }
        }
    }
}

extension BenchExport {
    /// A text for somebody else's eyes: the home folder is `~`, as its path holds the person's name. A path that was cut
    /// short in the middle of that name, as a step's command is at its 80 characters, too.
    static func nameless(_ text: String, home: String = homeURL.path) -> String {
        guard home.count > 1 else { return text }
        let whole = NSRegularExpression.escapedPattern(for: home) + "(?![A-Za-z0-9_.-])"
        var text = text.replacingOccurrences(of: whole, with: "~", options: .regularExpression)
        let folder = (home as NSString).deletingLastPathComponent
        for length in stride(from: home.count - 1, to: folder.count, by: -1) { text = text.replacingOccurrences(of: home.prefix(length) + "…", with: "~…") }
        return text
    }
    /// A result as its export has it: without where its runs' folders are on this Mac.
    static func placeless(_ result: BenchResult) -> BenchResult {
        var result = result
        for index in result.runs.indices { result.runs[index].files = BenchFiles(folder: "", events: "", errors: "", verify: "") }
        return result
    }
}
