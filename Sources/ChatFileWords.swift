import Foundation

// A file that goes with a message to a harness that speaks ACP. A link to it is not enough: Qwen Code drops one that leads
// out of its folder, and one whose name has a space, Oh My Pi passes its name on without the path, and Mistral Vibe its
// address alone, and none of them says so. What the chat shows as sent has to reach the model, so it goes in the words, where
// every harness has it the same way: what is in the file, or its path where that would be too much.
//
//     What is in it?
//
//     [File: /someone/notes.txt · 2 lines]
//     beans
//     milk

enum ChatFileWords {
    /// The most of a file that goes in the words, about 8,000 tokens. A longer one the harness reads itself, in parts.
    static let most = 32 << 10

    /// A file's lines under its path, or the path alone.
    static func section(_ path: String, _ text: String?) -> String {
        guard let text else { return "[File: \(path)]" }
        let count = text.isEmpty ? 0 : text.components(separatedBy: "\n").count
        return "[File: \(path) · \(count) \(count == 1 ? "line" : "lines")]" + (text.isEmpty ? "" : "\n" + text)
    }

    /// What is in a file, as it goes in the words. Nil for a folder, for what is no text, and for more than `most`. In a chat
    /// that is kept to its folder only what the chat can read itself: the app is not held there, and a link that leads out
    /// may have taken the file's place since it was added.
    @concurrent static func read(_ path: String, for kept: KeptFiles?) async -> String? {
        let file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var info = stat(), name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= most, fcntl(file, F_GETPATH, &name) == 0 else { return nil }
        if let kept {
            let opened = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard !Fence.isKey(opened), !kept.shuts(opened) else { return nil }
        }
        guard let data = try? handle.read(upToCount: most + 1) ?? Data(), data.count <= most, !data.contains(0) else { return nil }
        return words(data)
    }
    /// The text of a file's bytes: without the mark some editors put before it, its lines ended as the message's are, and
    /// without empty ones at its end, which some harnesses cut off.
    static func words(_ data: Data) -> String? {
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        if text.unicodeScalars.first == "\u{FEFF}" { text.unicodeScalars.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        while let last = text.unicodeScalars.last, CharacterSet.whitespacesAndNewlines.contains(last) { text.unicodeScalars.removeLast() }
        return text
    }

    /// Takes the files off the end of a message's lines as a harness kept them, and gives their paths. The first line from
    /// which one file follows the other to the very end begins them: what is in a file may look like one itself.
    static func taken(from lines: inout [String]) -> [String] { handed(from: &lines).map(\.path) }
    /// The same with how long what is in each was, nil for one that is only named.
    static func handed(from lines: inout [String]) -> [(path: String, length: ContextLength)] {
        for start in lines.indices where lines[start].hasPrefix("[File: /") {
            var paths: [(path: String, length: ContextLength)] = [], at = start
            while at < lines.count, let (path, count) = head(lines[at]), at + 1 + count <= lines.count {
                paths.append((path, ContextLength(characters: count > 0 ? ContextMeasure.length(lines[at + 1 ..< at + 1 + count].joined(separator: "\n")) : nil)))
                at += 1 + count
            }
            guard at == lines.count else { continue }
            lines.removeSubrange(start...)
            if lines.last?.isEmpty == true { lines.removeLast() }
            return paths
        }
        return []
    }
    /// The last line of the files that follow a message's line, after an empty one, or that line where none do.
    static func end(of lines: [String], after line: Int) -> Int {
        var at = line + 1
        if at < lines.count, lines[at].isEmpty { at += 1 }
        let first = at
        while at < lines.count, let (_, count) = head(lines[at]), at + count < lines.count { at += 1 + count }
        return at > first ? at - 1 : line
    }
    private static func head(_ line: String) -> (path: String, lines: Int)? {
        guard line.hasPrefix("[File: /"), line.hasSuffix("]") else { return nil }
        let inside = String(line.dropFirst(7).dropLast())
        guard let mark = inside.range(of: #" · \d{1,5} lines?$"#, options: .regularExpression) else { return (inside, 0) }
        return (String(inside[..<mark.lowerBound]), Int(inside[mark].filter(\.isASCII).filter(\.isNumber)) ?? 0)
    }
}

extension ChatSessionController {
    /// The files with what is in them, for a harness that is handed that rather than opening the file itself.
    func filled(_ attachments: [ChatAttachment]) async -> [ChatAttachment] {
        var filled = attachments
        let kept = keptTo()
        for index in filled.indices {
            filled[index].words = filled[index].kind == .file && AcpHarness.harnesses.contains(harness) ? await ChatFileWords.read(filled[index].path, for: kept) : nil
            filled[index].length = ContextLength(characters: filled[index].words.map(ContextMeasure.length))
        }
        return filled
    }
}
