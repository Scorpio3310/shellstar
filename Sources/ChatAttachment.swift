import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

// What the person sends with a message in the Chat view: pictures, other files, elements of the browser's page and notes on
// lines in Review (ChatLineNote.swift).
// Pictures are made ready as they are added (`ChatAttachments.prepare`): a kind every model reads, no larger than a
// model is sent. Each engine writes a message's `parts` in its program's own words.

/// Whether the chat's model takes pictures, as its engine's model list says (`Model.vision`).
enum ChatVision: Equatable, Sendable {
    case sees, blind, unknown

    init(_ vision: Bool?) { self = vision.map { $0 ? .sees : .blind } ?? .unknown }
}

/// A message as the parts every harness's input is made of, by the one builder of each engine. Claude Code takes them as
/// content blocks (the words with the files as @-mentions, and each picture in base64, `ClaudeStreamEngine.send`), Codex
/// as input items (`localImage` for a picture, `CodexAppServerEngine.input`), the ACP agents as content blocks
/// (`AcpEngine.prompt`), and Pi as its prompt's words and images (`PiRpcEngine.prompt`).
enum ChatInputPart: Equatable, Sendable {
    /// What the person wrote, after a line for each element pointed at, and the paths of pictures the model can't see.
    case text(String)
    /// A picture for the model to see.
    case image(path: String)
    /// A file for the harness to read itself. One whose text goes along (`ChatAttachment.words`) is in the words instead.
    case file(path: String)
}

extension ChatUserMessage {
    /// The words first, then the pictures and the files, in the order they were added. An element is its line in the
    /// words and its picture among the pictures; a picture the model can't see is its path in the words.
    var parts: [ChatInputPart] {
        var words: [String] = [], rest: [ChatInputPart] = []
        for attachment in attachments where attachment.kind == .element {
            guard let element = attachment.element else { continue }
            let pictured = !attachment.path.isEmpty
            words.append(pictured && attachment.blind ? ChatElement.line(element.line, picture: attachment.path) : element.line)
            if pictured, !attachment.blind { rest.append(.image(path: attachment.path)) }
        }
        // Notes are in the text by now (`ChatSessionController.outgoing`). One that isn't goes all the same.
        let text = ChatLineNote.told(attachments.compactMap(\.note), text, folder: "")
        if !text.isEmpty { words.append(text) }
        for attachment in attachments {
            switch attachment.kind {
            case .element, .note: continue
            case .image where attachment.blind: words.append("[Image: \(attachment.path)]")
            case .image: rest.append(.image(path: attachment.path))
            case .file where attachment.words != nil: continue
            case .file: rest.append(.file(path: attachment.path))
            }
        }
        let files = attachments.filter { $0.kind == .file && $0.words != nil }.map { ChatFileWords.section($0.path, $0.words) }
        let said = [words.joined(separator: "\n"), files.joined(separator: "\n")].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return (said.isEmpty ? [] : [.text(said)]) + rest
    }
}

extension ChatElement {
    /// The line with its picture's path, for a model that can't see the picture: as Option-click types it.
    static func line(_ line: String, picture: String) -> String {
        guard line.hasSuffix("]") else { return line }
        return String(line.dropLast()) + " · picture " + (picture.contains(" ") ? "\"\(picture)\"" : picture) + "]"
    }

    /// An element's line read back, as `BrowserPick.line` writes it: `[Browser: head · selector · page]`, and the path
    /// of its picture at the end when the model could not see it. Nil for any other line. A pick always has its page,
    /// so a line has two parts at least, and of two the second is the page.
    static func read(_ line: String) -> (element: ChatElement, picture: String?)? {
        guard line.hasPrefix("[Browser: "), line.hasSuffix("]"), !line.contains("\n") else { return nil }
        var parts = String(line.dropFirst(10).dropLast()).components(separatedBy: " · ")
        var picture: String?
        if let last = parts.last, last.hasPrefix("picture /") || last.hasPrefix("picture \"/") {
            var path = String(last.dropFirst(8))
            if path.count > 2, path.hasPrefix("\""), path.hasSuffix("\"") { path = String(path.dropFirst().dropLast()) }
            picture = path
            parts.removeLast()
        }
        guard parts.count >= 2, let head = parts.first,
              let role = head.range(of: #"^[a-z][a-z0-9-]{0,23}( "([^"\\]|\\.)*")?"#, options: .regularExpression) else { return nil }
        let page = parts[parts.count - 1]
        let selector = parts.count > 2 ? parts[1 ..< parts.count - 1].joined(separator: " · ") : nil
        let ref = head.range(of: #" \[(t\d+:)?e\d+\]"#, options: .regularExpression).map { String(head[$0].dropFirst(2).dropLast()) }
        let host = page.hasPrefix("/") ? (page as NSString).lastPathComponent : String(page.split(separator: "/").first ?? "")
        let element = ChatElement(line: "[Browser: " + parts.joined(separator: " · ") + "]", label: String(head[role]), host: host,
                                  ref: ref, selector: selector, page: page)
        return (element, picture)
    }
}

extension ChatUserMessage {
    /// A message as a harness kept it: the words that `parts` made, the pictures that went beside them (their files) and
    /// the files a harness keeps apart from the words. What `parts` added to the words comes back as what it stood for:
    /// an element's line as its chip, the path of a picture the model could not see as that picture, and Claude Code's
    /// @-mentions at the end as the files they name. The elements went first, so they take the first pictures when
    /// there is one for each of them.
    static func restored(_ text: String, pictures: [String] = [], files: [String] = []) -> ChatUserMessage {
        var lines = text.components(separatedBy: "\n"), mentioned: [String] = [], unseen: [String] = []
        let handed = ChatFileWords.handed(from: &lines)
        if let last = lines.last, let paths = mentions(last) {
            mentioned = paths
            lines.removeLast()
            if lines.last?.isEmpty == true { lines.removeLast() }
        }
        while let last = lines.last, last.hasPrefix("[Image: /"), last.hasSuffix("]") {
            unseen.insert(String(last.dropFirst(8).dropLast()), at: 0)
            lines.removeLast()
        }
        var elements: [(element: ChatElement, picture: String?)] = []
        while let first = lines.first, let read = ChatElement.read(first) {
            elements.append(read)
            lines.removeFirst()
        }
        var pictures = pictures[...]
        let seen = elements.filter { $0.picture == nil }.count, pictured = seen > 0 && pictures.count >= seen
        var attachments: [ChatAttachment] = elements.map { read in
            if let picture = read.picture { return ChatAttachment(path: picture, kind: .element, element: read.element, blind: true) }
            return ChatAttachment(path: pictured ? pictures.removeFirst() : "", kind: .element, element: read.element)
        }
        var count = 0
        func title(_ path: String) -> String? {
            count += 1
            return ChatAttachments.anonymous(path) ? "Image \(count)" : nil
        }
        attachments += pictures.map { ChatAttachment(path: $0, kind: .image, name: title($0)) }
        attachments += unseen.map { ChatAttachment(path: $0, kind: .image, name: title($0), blind: true) }
        // An agent may say a file again as a link as well.
        var named: Set<String> = []
        attachments += (mentioned + handed.map(\.path) + files).filter { named.insert($0).inserted }.map { path in
            ChatAttachment(path: path, kind: .file, length: handed.first { $0.path == path }?.length ?? ContextLength())
        }
        return ChatUserMessage(text: lines.joined(separator: "\n"), attachments: attachments)
    }

    /// A message as Codex keeps it: its text items, the words and then a file's path in each of the others (see
    /// `CodexAppServerEngine.input`), and its pictures. A message of files alone begins with one.
    static func restored(texts: [String], pictures: [String]) -> ChatUserMessage {
        var words: [String] = [], files: [String] = []
        for (index, text) in texts.enumerated() {
            let path = text.hasPrefix("/") && !text.contains("\n")
            if path, index > 0 || texts.count > 1 && texts.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\n") }) {
                files.append(text)
            } else {
                words.append(text)
            }
        }
        return restored(words.joined(separator: "\n"), pictures: pictures, files: files)
    }

    /// The paths of a line of Claude Code's @-mentions alone, as `ClaudeStreamEngine.prompt` writes them: `@/a/b.txt
    /// @"/c/d e.pdf"`. Nil for a line with anything else in it.
    private static func mentions(_ line: String) -> [String]? {
        var paths: [String] = [], rest = Substring(line)
        while !rest.isEmpty {
            guard rest.hasPrefix("@") else { return nil }
            rest.removeFirst()
            let path: Substring
            if rest.hasPrefix("\"") {
                guard let end = rest.dropFirst().firstIndex(of: "\"") else { return nil }
                path = rest[rest.index(after: rest.startIndex) ..< end]
                rest = rest[rest.index(after: end)...]
            } else {
                let end = rest.firstIndex(of: " ") ?? rest.endIndex
                path = rest[..<end]
                rest = rest[end...]
            }
            guard path.hasPrefix("/"), path.count > 1 else { return nil }
            paths.append(String(path))
            guard rest.isEmpty || rest.hasPrefix(" ") else { return nil }
            rest = rest.drop { $0 == " " }
        }
        return paths.isEmpty ? nil : paths
    }
}

/// A picture as the models take one.
enum ChatPicture {
    /// The kinds every harness sends as they are, by their media types.
    static let sent: [String: String] = ["public.png": "image/png", "public.jpeg": "image/jpeg", "com.compuserve.gif": "image/gif",
                                          "org.webmproject.webp": "image/webp"]

    /// The picture's bytes and media type, or nil for a file of another kind. One that cannot be read is refused.
    static func read(_ path: String) throws -> (mediaType: String, data: Data)? {
        guard let data = FileManager.default.contents(atPath: path) else {
            throw ChatEngineError.refused("Can't read \((path as NSString).lastPathComponent).")
        }
        return kind(of: data).map { ($0, data) }
    }

    /// The media type by the file's first bytes: PNG, JPEG, GIF or WebP.
    static func kind(of data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if head.starts(with: Array("GIF8".utf8)) { return "image/gif" }
        if head.count == 12, head.starts(with: Array("RIFF".utf8)), head[8...].elementsEqual("WEBP".utf8) { return "image/webp" }
        return nil
    }
}

/// Why something could not be added, in the person's words.
struct ChatAttachmentRefusal: Error, Equatable {
    var words: String
}

enum ChatAttachments {
    /// The most pictures one message takes: Anthropic's API takes no more at this size.
    static let mostPictures = 20
    /// The long edge a picture is brought down to, as Claude Code does with a picture pasted into its terminal. More
    /// costs a local model's time and context and shows it nothing it can use.
    static let longestEdge = 2000
    /// The most a picture's file may hold as it goes: its base64 stays under the 5 MB that Anthropic's API takes.
    static let mostBytes = 3_750_000
    /// A picture larger than this is not opened.
    static let mostOriginal = 200 << 20
    /// How long pasted pictures and the smaller copies are kept: as long as Claude Code keeps its chats by default.
    static let kept: TimeInterval = 30 * 86_400

    /// Where pasted pictures, smaller copies and pictures of elements go, which only this user can enter.
    @MainActor static var folder = home
    /// The folder as the config folder has it, for what reads conversations away from the main actor.
    static let home = Store().file("attachments")

    /// Whether the file's name is one the app or a harness made up (a UUID, a hash), which says nothing to the person.
    static func anonymous(_ path: String) -> Bool {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return UUID(uuidString: stem) != nil || (stem.count >= 32 && stem.allSatisfy(\.isHexDigit))
    }

    /// A picture from a conversation's records, kept in `folder` by what it holds, so that reading the conversation
    /// again finds it there: a file only this user can read. Nil for bytes of a kind no model takes. A picture read
    /// again counts as new, so that `sweep` keeps it while its conversation is shown.
    static func keep(_ data: Data, in folder: URL) -> String? {
        guard let kind = ChatPicture.kind(of: data), data.count <= mostOriginal, (try? BrowserHub.guarded(folder)) != nil else { return nil }
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        let file = folder.appendingPathComponent(name + "." + (UTType(mimeType: kind)?.preferredFilenameExtension ?? "png"))
        if FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return file.path
        }
        return FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) ? file.path : nil
    }

    // MARK: Making them ready

    /// A file the person chose or dropped, ready to go: a picture of a kind every model reads and no larger than they
    /// are sent, a copy when it had to change; any other file, or a folder, as it is.
    static func prepare(_ url: URL, in folder: URL) throws(ChatAttachmentRefusal) -> ChatAttachment {
        let name = url.lastPathComponent
        var directory: ObjCBool = false
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else {
            throw ChatAttachmentRefusal(words: "\(name) is no longer there.")
        }
        guard !directory.boolValue, picture(url) else { return ChatAttachment(path: url.path, kind: .file) }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw ChatAttachmentRefusal(words: "Can't read \(name).") }
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard bytes <= mostOriginal else {
            throw ChatAttachmentRefusal(words: "\(name) is too large to send (\(size(bytes))). Pictures up to \(size(mostOriginal)) can be added.")
        }
        // A file that says it is a picture but can't be read as one is sent as a file, for the harness to make of it.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            return ChatAttachment(path: url.path, kind: .file)
        }
        if fits(source, bytes: bytes) { return ChatAttachment(path: url.path, kind: .image) }
        return ChatAttachment(path: try copy(source, named: name, in: folder).path, kind: .image, name: name)
    }

    /// A picture from the pasteboard, kept in `folder`: as it came when it fits, else made to.
    static func prepare(picture data: Data, named name: String = "Pasted Image", in folder: URL) throws(ChatAttachmentRefusal) -> ChatAttachment {
        guard data.count <= mostOriginal else {
            throw ChatAttachmentRefusal(words: "The picture is too large to send (\(size(data.count))).")
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw ChatAttachmentRefusal(words: "The pasted picture can't be read.")
        }
        if fits(source, bytes: data.count), let type = ChatPicture.kind(of: data) {
            let file = try write(data, extension: type == "image/jpeg" ? "jpg" : String(type.dropFirst(6)), in: folder)
            return ChatAttachment(path: file.path, kind: .image, name: name)
        }
        return ChatAttachment(path: try copy(source, named: name, in: folder).path, kind: .image, name: name)
    }

    /// Whether a file is a picture by its kind. An SVG is text the harness can read, and a PDF a document: files.
    static func picture(_ url: URL) -> Bool {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension)
        guard let type, type.conforms(to: .image) else { return false }
        return !type.conforms(to: .svg)
    }

    /// A picture that goes as it is: a kind every model reads, no longer than `longestEdge`, no larger than `mostBytes`,
    /// and the right way up without the camera's note of how it was held, which not every model's server reads. A GIF
    /// of several frames is made one picture.
    private static func fits(_ source: CGImageSource, bytes: Int) -> Bool {
        guard let type = CGImageSourceGetType(source) as String?, ChatPicture.sent[type] != nil, bytes <= mostBytes,
              CGImageSourceGetCount(source) == 1, let (width, height) = pixels(source) else { return false }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return max(width, height) <= longestEdge && (properties?[kCGImagePropertyOrientation] as? Int ?? 1) == 1
    }

    static func pixels(_ source: CGImageSource) -> (Int, Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        // Turned a quarter, as the picture shows.
        if let turn = properties[kCGImagePropertyOrientation] as? Int, (5 ... 8).contains(turn) { return (height, width) }
        return (width, height)
    }

    /// A copy no longer than `longestEdge` and no larger than `mostBytes`, the right way up: a PNG where the picture
    /// is a screenshot or has see-through parts, a JPEG for a photo or where a PNG would be too large.
    private static func copy(_ source: CGImageSource, named name: String, in folder: URL) throws(ChatAttachmentRefusal) -> URL {
        let longest = pixels(source).map { max($0.0, $0.1) } ?? longestEdge
        let type = CGImageSourceGetType(source) as String? ?? ""
        let photo = ["public.jpeg", "public.heic", "public.heif", "com.canon.cr2-raw-image", "public.camera-raw-image"].contains(type)
            || UTType(type)?.conforms(to: .rawImage) == true
        // Whether it is see-through, as the file says. A HEIC photo says nothing of it and decodes with an alpha channel
        // all the same: a photo is taken to be opaque.
        let declared = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyHasAlpha] as? Bool
            ?? (photo ? false : nil)
        var edge = min(longest, longestEdge)
        for attempt in 0 ..< 6 {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: edge, kCGImageSourceShouldCacheImmediately: true]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw ChatAttachmentRefusal(words: "\(name) can't be read as a picture.")
            }
            let clear = declared ?? ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
            // The first try keeps the picture's own kind of copy; later ones go smaller, as JPEGs unless it is see-through.
            let jpeg = clear ? false : photo || attempt > 0
            if let data = encode(image, jpeg: jpeg), data.count <= mostBytes {
                return try write(data, extension: jpeg ? "jpg" : "png", in: folder)
            }
            if !(clear || jpeg) { continue }
            edge = Int(Double(edge) * 0.75)
        }
        throw ChatAttachmentRefusal(words: "\(name) is too large to send, even made smaller.")
    }

    private static func encode(_ image: CGImage, jpeg: Bool) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, (jpeg ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary : nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Writes a file of the person's that only they can read, in a folder only they can enter. Files of the folder
    /// older than `kept` go.
    static func write(_ data: Data, extension kind: String, in folder: URL) throws(ChatAttachmentRefusal) -> URL {
        do { try BrowserHub.guarded(folder) } catch {
            throw ChatAttachmentRefusal(words: "Can't keep the picture in \(folder.path).")
        }
        sweep(folder)
        let file = folder.appendingPathComponent(UUID().uuidString + "." + kind)
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw ChatAttachmentRefusal(words: "Can't keep the picture in \(folder.path).")
        }
        return file
    }

    static func sweep(_ folder: URL, now: Date = Date()) {
        let old = now.addingTimeInterval(-kept)
        for item in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let date = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date < old {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    /// "1.2 MB", "340 KB".
    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: The pasteboard

    /// What a paste adds: files copied in the Finder, or a picture with no words beside it but its address. Nil
    /// leaves the paste to the field: words.
    enum Paste: Equatable {
        case files([URL])
        case picture(Data)
    }

    @MainActor static func paste(from pasteboard: NSPasteboard) -> Paste? {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { return .files(files) }
        let words = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Copy Image in a browser puts the picture's address beside it.
        guard words.isEmpty || (URL(string: words)?.scheme.map { ["http", "https", "file", "data"].contains($0.lowercased()) } ?? false)
        else { return nil }
        for type in [NSPasteboard.PasteboardType.png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .tiff,
                     NSPasteboard.PasteboardType(UTType.heic.identifier), NSPasteboard.PasteboardType(UTType.webP.identifier)] {
            if let data = pasteboard.data(forType: type), !data.isEmpty { return .picture(data) }
        }
        return nil
    }
}

// MARK: The composer's attachments

extension ChatSessionController {
    /// Adds files the person chose or dropped, pictures made ready on the way. What could not be added says why under
    /// the attachments.
    func attach(_ urls: [URL]) async {
        let folder = ChatAttachments.folder
        // What the chat could not be given is not added, and says so now rather than when the message goes.
        let shut = LooseFiles.shut(urls.filter(\.isFileURL), for: keptTo())
        var made: [ChatAttachment] = [], refused = shut.words
        for url in urls where url.isFileURL && !shut.refused.contains(url) {
            do throws(ChatAttachmentRefusal) { made.append(try await Self.prepared(url, in: folder)) } catch { refused.append(error.words) }
        }
        add(made, refused: refused)
    }

    /// Adds a picture from the pasteboard.
    func attach(picture data: Data, named name: String = "Pasted Image") async {
        let folder = ChatAttachments.folder
        do throws(ChatAttachmentRefusal) { add([try await Self.prepared(data, named: name, in: folder)]) } catch { add([], refused: [error.words]) }
    }

    @concurrent nonisolated private static func prepared(_ url: URL, in folder: URL) async throws(ChatAttachmentRefusal) -> ChatAttachment {
        try ChatAttachments.prepare(url, in: folder)
    }
    @concurrent nonisolated private static func prepared(_ data: Data, named name: String, in folder: URL) async throws(ChatAttachmentRefusal) -> ChatAttachment {
        try ChatAttachments.prepare(picture: data, named: name, in: folder)
    }

    /// Adds attachments that are ready, each once, as many pictures as a message takes.
    func add(_ new: [ChatAttachment], refused: [String] = []) {
        var refused = refused, added: [ChatAttachment] = []
        defer {
            // VoiceOver says what a paste or a drop added, which shows only as chips, and what could not be.
            let said = [added.isEmpty ? nil : ChatAttachmentWords.added(added), added.contains { $0.kind == .note } ? ChatLineNote.going(notes.count) : nil, attachmentNote].compactMap { $0 }
            if !said.isEmpty { AccessibilityNotification.Announcement(said.joined(separator: ". ")).post() }
        }
        for attachment in new where !attachments.contains(where: { $0.id == attachment.id }) {
            let pictures = attachments.filter { $0.kind == .image || ($0.kind == .element && !$0.path.isEmpty) }.count
            if attachment.kind == .note {
                guard attachments.count(where: { $0.kind == .note }) < ChatLineNote.most else { refused.append(ChatLineNote.full); break }
            } else if attachment.kind != .file, !(attachment.kind == .element && attachment.path.isEmpty), pictures >= ChatAttachments.mostPictures {
                refused.append("A message takes at most \(ChatAttachments.mostPictures) pictures.")
                break
            }
            attachments.append(attachment)
            added.append(attachment)
        }
        attachmentNote = refused.isEmpty ? nil : refused.joined(separator: " ")
    }

    func detach(_ id: String) {
        attachments.removeAll { $0.id == id }
        attachmentNote = nil
    }

    /// Whether the pictures go as pictures: the harness takes them (`ChatCapabilities.images`) and the model sees.
    var sight: ChatVision { capabilities.images && !withheld ? vision : .blind }
    /// These give a model pictures only where they are told that it sees them, which the app says only of a model known to
    /// (`Recipe.plan`): to another Mistral Vibe sends "[Image]", Qwen Code "[image: image/png]", and the picture is lost.
    /// They go as their paths then, and the composer says so.
    ///
    /// Hermes Agent loses none. It has a model describe the picture in a side task: the chat's own, unless its settings say
    /// that this one can't see. Then the picture goes to OpenRouter, Nous or DeepInfra, where the person is signed in to one
    /// (seen in 1.0.4 and 1.0.8). Nothing a run can say changes that: side tasks run in its gateway and go by its
    /// config.yaml alone. So a picture is handed to it only where the chat's model surely takes it. That doesn't close it: a
    /// model that looks at the path with Hermes's own tool sends the picture the same way (see the guide's words on it).
    static let seesWhenTold: Set<String> = ["codex", "copilot", "pi", "opencode", "omp", "qwen", "vibe", "hermes"]
    private var withheld: Bool { unlisted || vision != .sees && Self.seesWhenTold.contains(harness) }
    /// Goose 1.63.0 gives pictures to the models it knows from a list of its own, and only a file in the person's settings
    /// could add one: a local model gets "[image omitted: model does not support vision]" (VM), also one that sees.
    private var unlisted: Bool { harness == "goose" }

    /// What the composer says of pictures that go as their paths, nil while they go as pictures.
    var blindness: String? {
        if !capabilities.images { return ChatAttachmentWords.unpictured(Harness.named(harness).name) }
        if vision != .blind, unlisted { return ChatAttachmentWords.unlisted(Harness.named(harness).name) }
        if vision != .blind, withheld {
            let name = Harness.named(harness).name
            return harness == "hermes" ? ChatAttachmentWords.elsewhere(name) : ChatAttachmentWords.withheld(name)
        }
        return vision == .blind ? ChatAttachmentWords.blind(model) : nil
    }

    /// The attachments as they go to the model: pictures it can't see as their paths.
    static func seen(_ attachments: [ChatAttachment], by vision: ChatVision) -> [ChatAttachment] {
        attachments.map { attachment in
            var seen = attachment
            seen.blind = vision == .blind && attachment.kind != .file && attachment.kind != .note
            return seen
        }
    }
}

extension OpenChat {
    /// Puts an element pointed at in the browser on the Chat view's composer, and the keyboard back there. False when
    /// the chat is in its terminal, or its program has gone.
    func attach(_ attachment: ChatAttachment) -> Bool {
        guard running, let conversation else { return false }
        conversation.add([attachment])
        ChatAttachments.focus(conversation)
        return true
    }
}

extension ChatAttachments {
    /// Asks the composer of the conversation for the keyboard (see `ChatAttachmentHandling`).
    static let focusing = Notification.Name("ShellstarChatComposerFocus")
    @MainActor static func focus(_ conversation: ChatSessionController) {
        NotificationCenter.default.post(name: focusing, object: conversation)
        WritingField.ask(for: conversation)
    }
}
