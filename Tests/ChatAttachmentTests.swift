import Foundation
import AppKit
import ImageIO
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

// What goes with a message in the Chat view: pictures made ready as they are added, files, elements pointed at in the
// browser, how each engine sends them, which models see pictures, paste and drop, and their pictures.
// SHELLSTAR_TEST_ONLY=attach runs these alone, and SHELLSTAR_RENDER_ONLY=attachments draws their pictures.

/// Pictures drawn for the checks.
private enum Drawn {
    /// A picture of `width` by `height`: soft colours, or with `noise` random pixels, which no codec makes small.
    static func image(_ width: Int, _ height: Int, alpha: Bool = false, noise: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
        if noise, let data = context.data {
            arc4random_buf(data, context.bytesPerRow * height)
        } else {
            if alpha { context.clear(CGRect(x: 0, y: 0, width: width, height: height)) }
            context.setFillColor(CGColor(srgbRed: 0.35, green: 0.55, blue: 0.95, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            context.setFillColor(CGColor(srgbRed: 0.98, green: 0.62, blue: 0.3, alpha: 1))
            context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height / 2))
        }
        return context.makeImage()!
    }

    /// The picture in a file's format. `turned`: the EXIF orientation. Several frames make an animated GIF.
    static func data(_ image: CGImage, _ type: UTType, turned: Int? = nil, frames: Int = 1) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil) else { return nil }
        for _ in 0 ..< frames {
            CGImageDestinationAddImage(destination, image, turned.map { [kCGImagePropertyOrientation: $0] as CFDictionary })
        }
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    static func size(_ path: String) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return ChatAttachments.pixels(source)
    }

    /// Draws with AppKit into a PNG, top left first.
    static func png(_ width: Int, _ height: Int, _ draw: (CGRect) -> Void) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let cg = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        // Flipped, so that words are drawn the right way up too.
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        draw(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    static func text(_ words: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular, colour: NSColor) {
        NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: colour])
            .draw(with: CGRect(x: point.x, y: point.y, width: 2000, height: size * 1.4), options: [.usesLineFragmentOrigin])
    }
    static func box(_ rect: CGRect, _ colour: NSColor, radius: CGFloat = 0) {
        colour.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    /// A landing page as a screenshot shows it, for the pictures.
    static func landing() -> Data {
        png(1440, 900) { frame in
            box(frame, NSColor(srgbRed: 0.985, green: 0.975, blue: 0.96, alpha: 1))
            box(CGRect(x: 0, y: 0, width: 1440, height: 72), .white)
            box(CGRect(x: 56, y: 24, width: 26, height: 26), NSColor(srgbRed: 0.45, green: 0.27, blue: 0.16, alpha: 1), radius: 13)
            text("Bean & Ember", at: CGPoint(x: 94, y: 22), size: 22, weight: .semibold, colour: NSColor(white: 0.12, alpha: 1))
            for (index, word) in ["Menu", "Beans", "Visit", "Cart"].enumerated() {
                text(word, at: CGPoint(x: 980 + index * 100, y: 25), size: 17, colour: NSColor(white: 0.3, alpha: 1))
            }
            text("Roasted this", at: CGPoint(x: 96, y: 210), size: 72, weight: .bold, colour: NSColor(white: 0.1, alpha: 1))
            text("morning.", at: CGPoint(x: 96, y: 300), size: 72, weight: .bold, colour: NSColor(srgbRed: 0.75, green: 0.36, blue: 0.16, alpha: 1))
            text("Small-batch coffee, delivered while it is still fresh.", at: CGPoint(x: 98, y: 410), size: 22, colour: NSColor(white: 0.38, alpha: 1))
            box(CGRect(x: 96, y: 480, width: 190, height: 58), NSColor(srgbRed: 0.75, green: 0.36, blue: 0.16, alpha: 1), radius: 29)
            text("Shop beans", at: CGPoint(x: 135, y: 495), size: 20, weight: .semibold, colour: .white)
            let gradient = NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.78, blue: 0.5, alpha: 1), NSColor(srgbRed: 0.78, green: 0.38, blue: 0.2, alpha: 1)])!
            gradient.draw(in: NSBezierPath(roundedRect: CGRect(x: 800, y: 150, width: 540, height: 620), xRadius: 36, yRadius: 36), angle: -60)
            box(CGRect(x: 960, y: 330, width: 220, height: 260), NSColor(white: 1, alpha: 0.9), radius: 110)
            box(CGRect(x: 1010, y: 390, width: 120, height: 140), NSColor(srgbRed: 0.36, green: 0.2, blue: 0.12, alpha: 1), radius: 60)
        }
    }

    /// A photo of an evening sky.
    static func evening() -> Data {
        png(900, 1200) { frame in
            NSGradient(colors: [NSColor(srgbRed: 0.18, green: 0.2, blue: 0.45, alpha: 1), NSColor(srgbRed: 0.93, green: 0.45, blue: 0.4, alpha: 1),
                                NSColor(srgbRed: 0.99, green: 0.78, blue: 0.45, alpha: 1)])!.draw(in: frame, angle: -90)
            box(CGRect(x: 520, y: 660, width: 220, height: 220), NSColor(srgbRed: 1, green: 0.88, blue: 0.6, alpha: 0.95), radius: 110)
            NSColor(srgbRed: 0.12, green: 0.1, blue: 0.2, alpha: 1).setFill()
            let hills = NSBezierPath()
            hills.move(to: CGPoint(x: 0, y: 1200))
            hills.line(to: CGPoint(x: 0, y: 900))
            hills.curve(to: CGPoint(x: 900, y: 940), controlPoint1: CGPoint(x: 300, y: 780), controlPoint2: CGPoint(x: 600, y: 1080))
            hills.line(to: CGPoint(x: 900, y: 1200))
            hills.fill()
        }
    }

    /// The Sign In button as Point at Element cuts it out of the page, with its margin.
    static func button() -> Data {
        png(272, 112) { frame in
            box(frame, .white)
            box(CGRect(x: 16, y: 16, width: 240, height: 80), NSColor(srgbRed: 0.1, green: 0.42, blue: 0.95, alpha: 1), radius: 16)
            text("Sign In", at: CGPoint(x: 92, y: 36), size: 30, weight: .semibold, colour: .white)
        }
    }

    /// A small PDF of one page.
    static func pdf(_ url: URL) {
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(CGRect(x: 30, y: 330, width: 200, height: 20))
        context.endPDFPage()
        context.closePDF()
    }
}

private func mode(_ path: String) -> Int {
    ((try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

/// Claude Code as far as sending goes: what the engine writes, and nothing it says.
private final class ClaudeWire: Sendable {
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation
    private let lines = Mutex<[Data]>([])
    init() { (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self) }
    func link() -> ClaudeStreamLink {
        ClaudeStreamLink(output: output, send: { [self] data in lines.withLock { $0.append(data) }; return true },
                         interrupt: { true }, stop: { [self] in continuation.yield(.ended(0)); continuation.finish() })
    }
    var written: [ClaudeStreamJSON] { lines.withLock { $0 }.compactMap { ClaudeStreamJSON.parse(String(decoding: $0, as: UTF8.self)) } }
}

/// Claude Code as recorded in Tests/Fixtures/claude-stream/recorded/image.jsonl: it plays the program's lines up to the
/// app's next one, and plays on when the engine writes that line, the recorded ids put in place of the engine's.
private final class ClaudeTape: Sendable {
    private struct State {
        var steps: [(app: Bool, line: String)]
        var next = 0
        var ids: [(recorded: String, given: String)] = []
        var mismatches: [String] = []
    }
    private let state: Mutex<State>
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation
    init(_ text: String) {
        let steps = text.split(separator: "\n").compactMap { line -> (app: Bool, line: String)? in
            line.hasPrefix("> ") ? (true, String(line.dropFirst(2))) : line.hasPrefix("< ") ? (false, String(line.dropFirst(2))) : nil
        }
        state = Mutex(State(steps: steps))
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
    }
    func link() -> ClaudeStreamLink {
        ClaudeStreamLink(output: output, send: { [self] in take($0) }, interrupt: { true },
                         stop: { [self] in continuation.yield(.ended(0)); continuation.finish() })
    }
    var mismatches: [String] { state.withLock { $0.mismatches } }
    var done: Bool { state.withLock { $0.next == $0.steps.count } }
    /// The person's messages as the app wrote them.
    var sent: [ClaudeStreamJSON] {
        state.withLock { $0.steps.filter { $0.app }.compactMap { ClaudeStreamJSON.parse($0.line) }.filter { $0["type"]?.string == "user" } }
    }
    private func take(_ data: Data) -> Bool {
        state.withLock { state in
            let wrote = String(decoding: data, as: UTF8.self)
            // The question about the effort is newer than the recordings, and goes unanswered here.
            if ClaudeStreamJSON.parse(wrote)?["request"]?["subtype"]?.string == "get_settings" { return true }
            guard state.next < state.steps.count, state.steps[state.next].app, let line = ClaudeStreamJSON.parse(wrote),
                  let wanted = ClaudeStreamJSON.parse(state.steps[state.next].line) else {
                state.mismatches.append("not in the recording: " + wrote.prefix(300))
                return true
            }
            let same = wanted["type"]?.string == "user"
                ? line["message"] == wanted["message"] && line["parent_tool_use_id"] == wanted["parent_tool_use_id"]
                : line["type"] == wanted["type"] && line["request"] == wanted["request"]
            if !same { state.mismatches.append("wanted \(state.steps[state.next].line.prefix(300)), got \(wrote.prefix(300))") }
            for key in ["uuid", "request_id"] {
                if let recorded = wanted[key]?.string, let given = line[key]?.string, recorded != given { state.ids.append((recorded, given)) }
            }
            state.next += 1
            while state.next < state.steps.count, !state.steps[state.next].app {
                let played = state.ids.reduce(state.steps[state.next].line) { $0.replacingOccurrences(of: $1.recorded, with: $1.given) }
                continuation.yield(.line(Data(played.utf8)))
                state.next += 1
            }
            return true
        }
    }
}

/// The person's message that a recorded one is: its words, its pictures, and an element's line, with the element's
/// picture after it, as the composer has them.
private func recordedMessage(_ words: [String], pictures: [String]) -> ChatUserMessage {
    var lines = words.joined(separator: "\n").components(separatedBy: "\n")
    var attachments = pictures.map { ChatAttachment(path: $0, kind: .image) }
    if let first = lines.first, first.hasPrefix("[Browser: "), !attachments.isEmpty {
        lines.removeFirst()
        attachments[0] = ChatAttachment(path: attachments[0].path, kind: .element,
                                        element: ChatElement(line: first, label: #"button "Sign In""#, host: "localhost:5173"))
    }
    if let last = lines.last, last.hasPrefix("[Image: "), last.hasSuffix("]") {
        lines.removeLast()
        attachments.append(ChatAttachment(path: String(last.dropFirst(8).dropLast()), kind: .image, blind: true))
    }
    return ChatUserMessage(text: lines.joined(separator: "\n"), attachments: attachments)
}

extension Tests {
    static func chatAttachments(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("chat-attachments", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let kept = ChatAttachments.folder
        ChatAttachments.folder = root.appendingPathComponent("kept", isDirectory: true)
        defer { ChatAttachments.folder = kept }
        try attachmentPreparing(root)
        try attachmentParts(root)
        attachmentVision()
        try await attachmentComposer(root)
        try await attachmentEngines(root)
        try await attachmentEveryEngine(root)
        try await attachmentRecorded(root)
        try await attachmentPointing(root)
        try attachmentRestored(root)
        try await attachmentAccessible(root)
        try await attachmentDropping(root)
    }

    // MARK: As the harnesses took them

    /// Pictures sent to the real Claude Code and Codex in the VM, as recorded: the engines write what the app wrote then,
    /// line for line, and show what came back as the person's message with its pictures, once.
    static func attachmentRecorded(_ root: URL) async throws {
        let tape = ClaudeTape(try String(contentsOfFile: "Tests/Fixtures/claude-stream/recorded/image.jsonl", encoding: .utf8))
        let sent = tape.sent
        let picture = root.appendingPathComponent("recorded.png")
        guard let data = sent.first?["message"]?["content"]?.array?.last?["source"]?["data"]?.string, let bytes = Data(base64Encoded: data) else {
            return check(false, "The Claude Code recording has the picture it sent")
        }
        try bytes.write(to: picture)
        let claude = ClaudeStreamEngine { _, _ in tape.link() }
        let events = Task { () -> ChatTranscript in
            var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: "/Users/someone/project", model: "demo-model", permission: .ask))
            for await event in claude.events { chat.apply(event) }
            return chat
        }
        try await claude.start(ChatStart(folder: "/Users/someone/project", model: "demo-model", permission: .ask))
        for line in sent {
            let content = line["message"]?["content"]
            let blocks = content?.array ?? [.object(["type": .string("text"), "text": content ?? .string("")])]
            let message = recordedMessage(blocks.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil },
                                          pictures: blocks.filter { $0["type"]?.string == "image" }.map { _ in picture.path })
            try await claude.send(message)
            try await Task.sleep(for: .milliseconds(100))
        }
        _ = await until(.seconds(5)) { tape.done }
        try await Task.sleep(for: .milliseconds(200))
        await claude.stop()
        let chat = await events.value
        let users = chat.turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message } else { nil } }
        check(sent.count == 4 && tape.done && tape.mismatches.isEmpty,
              "Claude Code was sent pictures as image blocks after the words, an element's line before them, and a blind model's as paths, as recorded: \(tape.mismatches.prefix(2))")
        check(users.map { $0.attachments.map(\.kind) } == [[.image], [.element], [.image], [.image]] && users.last?.attachments.first?.blind == true
              && users.map(\.text) == ["What is in this picture?", "Make it blue", "", "Look"]
              && chat.turns.filter { $0.stop != nil }.count == 4,
              "Each message shows once, with its chips, though Claude Code says it back, and each turn ends: \(users.map(\.text))")

        // Codex.
        func value(_ line: String) -> CodexAppServer.JSON? { try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(line.utf8)) }
        var steps = try CodexScript.steps("recorded/image.jsonl")
        let listed = steps.compactMap { step -> CodexAppServer.JSON? in
            guard case .app(let line) = step, let request = value(line), request["method"]?.string == "model/list" else { return nil }
            return request["id"]
        }
        // The engine has no call for the list of models the driver asked for.
        steps = steps.filter { step in
            switch step {
            case .app(let line), .server(let line):
                guard let said = value(line), said["method"] == nil || said["method"]?.string == "model/list", let id = said["id"] else { return true }
                return !listed.contains(id)
            case .error: return true
            }
        }
        // The recording's app said its version as 1.0; this one says its own (`version`, which a check's name hides here).
        let own = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let expected = steps.compactMap { step -> CodexAppServer.JSON?? in
            guard case .app(let line) = step else { return nil }
            return value(line.replacingOccurrences(of: #""version":"1.0""#, with: #""version":"\#(own)""#))
        }
        let script = CodexScript(steps)
        let codex = CodexAppServerEngine(messages: "message") { _, _ in script.connection }
        let watch = CodexWatch(codex, model: "demo-model", permission: .ask)
        try await codex.start(ChatStart(folder: "/Users/someone/project", model: "demo-model", permission: .ask))
        var turns = 0
        // The engine says hello and starts the thread by itself; then the recording waits for the person's messages.
        func ready() async { _ = await until(.seconds(5)) { script.waiting.map { value($0)?["method"]?.string == "turn/start" } ?? true } }
        await ready()
        while let line = script.waiting, turns < 10 {
            guard let request = value(line), request["method"]?.string == "turn/start", let input = request["params"]?["input"]?.array else { break }
            turns += 1
            let message = recordedMessage(input.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil },
                                          pictures: input.compactMap { $0["type"]?.string == "localImage" ? $0["path"]?.string : nil })
            let before = script.position
            try await codex.send(message)
            _ = await until(.seconds(5)) { script.position != before }
            try await Task.sleep(for: .milliseconds(100))
            await ready()
        }
        _ = await until(.seconds(5)) { script.done }
        await codex.stop()
        _ = await watch.wait()
        let said = watch.chat.turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message } else { nil } }
        // The driver's list of models is left out, so the engine's requests are numbered from one less.
        func unnumbered(_ value: CodexAppServer.JSON?) -> CodexAppServer.JSON? {
            guard case .object(var members)? = value, members["method"] != nil else { return value }
            members["id"] = nil
            return .object(members)
        }
        check(turns == 5 && script.mismatches.isEmpty && script.done && script.written.map(unnumbered) == expected.map(unnumbered),
              "Codex was sent each picture as a localImage after the words, and an element's line before them, as recorded: \(script.mismatches.prefix(2)) "
              + "\(turns) turns, done \(script.done), "
              + (zip(script.written.map(unnumbered), expected.map(unnumbered)).first { $0.0 != $0.1 }.map {
                  "wrote " + ($0.0.map(CodexAppServerEngine.text) ?? "nil") + ", recorded " + ($0.1.map(CodexAppServerEngine.text) ?? "nil") } ?? "\(script.written.count) of \(expected.count) lines"))
        check(said.map { $0.attachments.map(\.kind) } == [[.image], [.image], [.element], [.image], [.image]]
              && said.map(\.text) == ["What is in this picture?", "And this one?", "Make it blue", "", "Look"],
              "Each message shows once, with its chips, though Codex says it back: \(said.map(\.text))")
    }

    // MARK: Making pictures ready

    static func attachmentPreparing(_ root: URL) throws {
        let fm = FileManager.default
        let folder = root.appendingPathComponent("prepared", isDirectory: true)
        func write(_ name: String, _ data: Data?) throws -> URL {
            let url = root.appendingPathComponent(name)
            try (data ?? Data()).write(to: url)
            return url
        }
        func prepared(_ url: URL) -> ChatAttachment? { try? ChatAttachments.prepare(url, in: folder) }
        func refusal(_ url: URL) -> String? {
            do throws(ChatAttachmentRefusal) { _ = try ChatAttachments.prepare(url, in: folder); return nil } catch { return error.words }
        }
        func copied(_ attachment: ChatAttachment?) -> Bool {
            attachment.map { URL(fileURLWithPath: $0.path).deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL } == true
        }

        let small = try write("small.png", Drawn.data(Drawn.image(300, 200), .png))
        check(prepared(small) == ChatAttachment(path: small.path, kind: .image),
              "A PNG that fits goes as it is, from where it is")
        let big = try write("big.png", Drawn.data(Drawn.image(4000, 2500, alpha: true), .png))
        let bigCopy = prepared(big)
        check(copied(bigCopy) && bigCopy?.kind == .image && bigCopy?.name == "big.png" && bigCopy?.path.hasSuffix(".png") == true
              && bigCopy.flatMap { Drawn.size($0.path) }.map { $0 == (2000, 1250) } == true,
              "A picture longer than 2000 pixels goes as a copy brought down to 2000, its shape kept, a PNG with its see-through parts, under its own name")
        check(mode(bigCopy?.path ?? "") == 0o600 && mode(folder.path) == 0o700, "The copy is the person's alone, in a folder that is theirs alone")
        let photo = try write("photo.jpg", Drawn.data(Drawn.image(3000, 4000), .jpeg))
        let photoCopy = prepared(photo)
        check(copied(photoCopy) && photoCopy?.path.hasSuffix(".jpg") == true && photoCopy.flatMap { Drawn.size($0.path) }.map { $0 == (1500, 2000) } == true,
              "A large photo goes as a smaller JPEG")
        let turned = try write("turned.jpg", Drawn.data(Drawn.image(200, 100), .jpeg, turned: 6))
        let turnedCopy = prepared(turned)
        check(copied(turnedCopy) && turnedCopy.flatMap { Drawn.size($0.path) }.map { $0 == (100, 200) } == true
              && turnedCopy.flatMap { CGImageSourceCreateWithURL(URL(fileURLWithPath: $0.path) as CFURL, nil) }
                .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }.map { $0[kCGImagePropertyOrientation] as? Int ?? 1 } == 1,
              "A photo held on its side goes the right way up, without the camera's note, which not every server reads")
        let tiff = try write("shot.tiff", Drawn.data(Drawn.image(400, 300), .tiff))
        let tiffCopy = prepared(tiff)
        check(copied(tiffCopy) && tiffCopy?.path.hasSuffix(".png") == true && tiffCopy?.name == "shot.tiff"
              && tiffCopy.flatMap { Drawn.size($0.path) }.map { $0 == (400, 300) } == true,
              "A kind models don't read, such as TIFF, goes as a PNG of the same size")
        if let heic = Drawn.data(Drawn.image(300, 300), .heic) {
            let heicCopy = prepared(try write("photo.heic", heic))
            check(copied(heicCopy) && heicCopy?.path.hasSuffix(".jpg") == true, "A HEIC photo goes as a JPEG")
        }
        let gif = try write("moving.gif", Drawn.data(Drawn.image(120, 80), .gif, frames: 2))
        check(copied(prepared(gif)), "An animated GIF goes as one picture of it")
        check(prepared(try write("still.gif", Drawn.data(Drawn.image(120, 80), .gif))) == ChatAttachment(path: root.appendingPathComponent("still.gif").path, kind: .image),
              "A GIF of one frame goes as it is")
        let noisy = try write("noisy.png", Drawn.data(Drawn.image(1900, 1900, noise: true), .png))
        let noisyCopy = prepared(noisy)
        let noisyBytes = noisyCopy.flatMap { try? fm.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? .max
        check(((try? fm.attributesOfItem(atPath: noisy.path)[.size] as? Int) ?? 0) > ChatAttachments.mostBytes
              && copied(noisyCopy) && noisyBytes <= ChatAttachments.mostBytes && noisyCopy?.path.hasSuffix(".jpg") == true,
              "A picture whose file is larger than 3.75 MB goes as a JPEG that is not: \(noisyBytes)")

        let svg = try write("logo.svg", Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"/>"#.utf8))
        check(prepared(svg) == ChatAttachment(path: svg.path, kind: .file), "An SVG is text for the harness to read: a file")
        let notes = try write("notes.md", Data("# Notes".utf8))
        check(prepared(notes) == ChatAttachment(path: notes.path, kind: .file), "Any other file goes as itself, by its path")
        let directory = root.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        check(prepared(directory) == ChatAttachment(path: directory.path, kind: .file), "So does a folder")
        let fake = try write("fake.png", Data("not a picture".utf8))
        check(prepared(fake) == ChatAttachment(path: fake.path, kind: .file), "A file named as a picture that is none goes as a file")
        check(refusal(root.appendingPathComponent("gone.png")) == "gone.png is no longer there.", "A file that has gone is refused, and says so")

        // Pasted pictures.
        let pasted = try? ChatAttachments.prepare(picture: Drawn.data(Drawn.image(200, 120), .png)!, in: folder)
        check(copied(pasted) && pasted?.name == "Pasted Image" && pasted?.path.hasSuffix(".png") == true && mode(pasted?.path ?? "") == 0o600,
              "A pasted picture that fits is kept as it came, as Pasted Image")
        let pastedTIFF = try? ChatAttachments.prepare(picture: Drawn.data(Drawn.image(200, 120), .tiff)!, in: folder)
        check(pastedTIFF?.path.hasSuffix(".png") == true && pastedTIFF.flatMap { Drawn.size($0.path) }.map { $0 == (200, 120) } == true,
              "A pasted TIFF, as a screenshot copies, is kept as a PNG")
        do throws(ChatAttachmentRefusal) {
            _ = try ChatAttachments.prepare(picture: Data("words".utf8), in: folder)
            check(false, "Pasted bytes that are no picture are refused")
        } catch {
            check(error.words == "The pasted picture can't be read.", "Pasted bytes that are no picture are refused")
        }

        // Kept for 30 days.
        let old = folder.appendingPathComponent("old.png")
        try Data([1]).write(to: old)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-31 * 86_400)], ofItemAtPath: old.path)
        let fresh = try ChatAttachments.write(Data([2]), extension: "png", in: folder)
        check(!fm.fileExists(atPath: old.path) && fm.fileExists(atPath: fresh.path) && fm.fileExists(atPath: bigCopy?.path ?? ""),
              "Pictures older than 30 days go as a new one is kept, and the others stay")
        check(ChatAttachments.size(1_234_567) == ByteCountFormatter.string(fromByteCount: 1_234_567, countStyle: .file), "Sizes are said as the Finder says them")
    }

    // MARK: How a message goes

    static func attachmentParts(_ root: URL) throws {
        let element = ChatElement(line: #"[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login]"#, label: #"button "Sign In""#,
                                  host: "localhost:5173", ref: "t1:e7", selector: "#signin", page: "localhost:5173/login")
        let picture = root.appendingPathComponent("small.png").path, notes = root.appendingPathComponent("notes.md").path
        let message = ChatUserMessage(text: "Make it blue", attachments: [
            ChatAttachment(path: picture, kind: .image), ChatAttachment(path: notes, kind: .file),
            ChatAttachment(path: "/k/e.png", kind: .element, element: element)])
        check(message.parts == [.text(element.line + "\nMake it blue"), .image(path: "/k/e.png"), .image(path: picture), .file(path: notes)],
              "The words come first, after a line for the element pointed at; then its picture, the other pictures and the files")
        let blind = ChatUserMessage(text: "Make it blue", attachments: ChatSessionController.seen(message.attachments, by: .blind))
        check(blind.parts == [.text(#"[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login · picture /k/e.png]"# + "\nMake it blue\n[Image: \(picture)]"),
                              .file(path: notes)],
              "To a model that can't see, the pictures go as their paths in the words, the element's as Option-click types it")
        check(ChatSessionController.seen(message.attachments, by: .sees).allSatisfy { !$0.blind }
              && ChatSessionController.seen(message.attachments, by: .unknown).allSatisfy { !$0.blind }
              && ChatSessionController.seen(message.attachments, by: .blind).map(\.blind) == [true, false, true],
              "Pictures go as pictures unless the model is known not to see them; files are files either way")
        check(ChatUserMessage(text: "", attachments: [ChatAttachment(path: "", kind: .element, element: element)]).parts == [.text(element.line)],
              "An element without a picture is its line alone")
        check(ChatElement.line(element.line, picture: "/my pics/e.png").hasSuffix(#" · picture "/my pics/e.png"]"#), "A path with a space is quoted")
        check(ChatUserMessage(text: "Hi").parts == [.text("Hi")] && ChatUserMessage(text: "", attachments: [ChatAttachment(path: picture, kind: .image)]).parts
              == [.image(path: picture)], "Words alone, or a picture alone")

        // ACP's content blocks.
        let acp = ChatUserMessage(text: "Make it blue", attachments: [
            ChatAttachment(path: picture, kind: .image), ChatAttachment(path: notes, kind: .file), ChatAttachment(path: picture, kind: .element, element: element)])
        var agent = Acp.Agent()
        agent.images = true
        let blocks = try AcpEngine.prompt(acp, agent: agent)
        let base64 = try Data(contentsOf: URL(fileURLWithPath: picture)).base64EncodedString()
        func block(_ members: [String: String]) -> AcpJSON { .object(members.mapValues { .string($0) }) }
        let shown = block(["type": "image", "mimeType": "image/png", "data": base64, "uri": URL(fileURLWithPath: picture).absoluteString])
        check(blocks == [block(["type": "text", "text": element.line + "\nMake it blue\n\n[File: \(notes)]"]), shown, shown],
              "For ACP: words as text, each picture in base64 with its media type, the element's first, and a file by its path in the words: \(blocks.map { $0["type"]?.string ?? "" })")
        agent.images = false
        let unpictured = try AcpEngine.prompt(acp, agent: agent)
        check(unpictured.map { $0["type"]?.string } == ["text"] && unpictured[0]["text"]?.string?.contains("[File: \(picture)]") == true, "An agent that takes no pictures gets the picture's path in the words")
        agent.images = true
        do {
            _ = try AcpEngine.prompt(message, agent: agent)
            check(false, "A picture that has gone since it was added stops the message, and says so")
        } catch {
            check(error as? ChatEngineError == .refused("Can't read e.png."), "A picture that has gone since it was added stops the message, and says so")
        }

        // Codex's input items.
        check(CodexAppServerEngine.input(message) == [.text(element.line + "\nMake it blue"), .localImage(path: "/k/e.png"), .localImage(path: picture), .text(notes)],
              "Codex gets the words, each picture as a localImage it reads, and a file's path")
    }

    // MARK: Which models see

    static func attachmentVision() {
        let omlx = #"{"models":[{"id":"Qwen3-VL-8B","model_type":"vlm","max_context_window":131072},{"id":"Qwen3-Coder-30B","model_type":"llm","max_context_window":131072},{"id":"Plain","max_context_window":131072}]}"#
        let catalog = try? Catalog.parse(Data(omlx.utf8), tool: "codex", settings: LocalSettings(), defaultID: "")
        check(catalog?.model("Qwen3-VL-8B")?.vision == true && catalog?.model("Qwen3-Coder-30B")?.vision == false && catalog?.model("Plain")?.vision == nil,
              "oMLX says a vision model is a vlm, and other models llm; a model of no type is not known")
        let tags = #"{"models":[{"name":"gemma3:12b","capabilities":["completion","vision"]},{"name":"qwen3-coder:30b","capabilities":["completion","tools"]},{"name":"old:1b"}]}"#
        let ollama = try? OllamaEngine.read(tags: Data(tags.utf8), running: Data(#"{"models":[]}"#.utf8), tool: "codex", server: 131072)
        check(ollama?.model("gemma3:12b")?.vision == true && ollama?.model("qwen3-coder:30b")?.vision == false && ollama?.model("old:1b")?.vision == nil,
              "Ollama says which models see in their capabilities")
        let lm = #"{"models":[{"type":"llm","key":"google/gemma-3-12b","capabilities":{"vision":true,"trained_for_tool_use":true}},{"type":"llm","key":"qwen/qwen3-coder-30b","capabilities":{"vision":false}},{"type":"llm","key":"other"}]}"#
        let studio = EndpointEngine.read(lmstudio: Data(lm.utf8), tool: "codex")
        check(studio.model("google/gemma-3-12b")?.vision == true && studio.model("qwen/qwen3-coder-30b")?.vision == false && studio.model("other")?.vision == nil,
              "LM Studio says it in each model's capabilities")
        let llama = #"{"models":[{"name":"gemma","model":"gemma","capabilities":["completion","multimodal"]},{"name":"coder","model":"coder","capabilities":["completion"]}],"data":[{"id":"gemma"},{"id":"coder"},{"id":"elsewhere"}]}"#
        let server = EndpointEngine.read(models: Data(llama.utf8), tool: "codex", preset: .llama)
        check(server.model("gemma")?.vision == true && server.model("coder")?.vision == false && server.model("elsewhere")?.vision == nil,
              "llama-server says multimodal for a model with its projector")
        let models = catalog?.models ?? []
        check(ChatAttachments.vision(of: "Qwen3-VL-8B", in: models) == .sees && ChatAttachments.vision(of: "Qwen3-Coder-30B", in: models) == .blind
              && ChatAttachments.vision(of: "Plain", in: models) == .unknown && ChatAttachments.vision(of: "elsewhere", in: models) == .unknown,
              "The chat's model sees, is blind, or is not known to be either")
        check(ChatAttachmentWords.blind("Qwen3-Coder-30B") == "Qwen3-Coder-30B can't see pictures. They go as their file paths.",
              "The composer says so, by the model's name")
    }

    // MARK: Read back

    /// A conversation read again shows its messages' attachments as they were sent: Claude Code's pictures from the
    /// transcript, which holds only their bytes, Codex's by their paths, and an element as its chip, for both.
    static func attachmentRestored(_ root: URL) throws {
        let line = #"[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login]"#
        let element = ChatElement(line: line, label: #"button "Sign In""#, host: "localhost:5173", ref: "t1:e7", selector: "#signin",
                                  page: "localhost:5173/login")
        check(ChatElement.read(line).map { $0.element == element && $0.picture == nil } == true,
              "An element's line reads back as the element its chip shows")
        let blindLine = ChatElement.line(line, picture: "/k/the element.png")
        check(ChatElement.read(blindLine).map { $0.element == element && $0.picture == "/k/the element.png" } == true,
              "With the picture's path a model that can't see got, as the element and its picture")
        check(ChatElement.read(#"[Browser: link "Docs" · example.com/docs]"#).map { $0.element.host == "example.com" && $0.element.selector == nil } == true
              && ChatElement.read("[Browser: but how?]") == nil && ChatElement.read("Look at [Browser: x]") == nil,
              "Of two parts the second is the page; words that only look like a line stay words")

        // What every engine sends comes back as it was.
        let e = root.appendingPathComponent("restored-e.png").path, a = root.appendingPathComponent("small.png").path
        let b = root.appendingPathComponent("big.png").path, notes = root.appendingPathComponent("notes.md").path
        let sent = ChatUserMessage(text: "Make it blue\nand bigger", attachments: [
            ChatAttachment(path: e, kind: .element, element: element), ChatAttachment(path: a, kind: .image),
            ChatAttachment(path: b, kind: .image, blind: true), ChatAttachment(path: "/k/files/the notes.md", kind: .file),
            ChatAttachment(path: notes, kind: .file)])
        var words = "", pictures: [String] = [], files: [String] = []
        for part in sent.parts {
            switch part {
            case .text(let text): words = text
            case .image(let path): pictures.append(path)
            case .file(let path): files.append(path)
            }
        }
        let claude = ChatUserMessage.restored(ClaudeStreamEngine.prompt(words, mentioning: files), pictures: pictures)
        check(claude == sent, "Claude Code's words and pictures read back as the message with its chips: \(claude)")
        let input = CodexAppServerEngine.input(sent)
        let codex = CodexAppServerEngine.message(CodexAppServer.UserMessage(id: "m", content: input, clientId: nil))
        check(codex == sent, "So do Codex's items: \(codex)")
        let only = ChatUserMessage(text: "", attachments: [ChatAttachment(path: notes, kind: .file), ChatAttachment(path: a, kind: .file)])
        check(CodexAppServerEngine.message(CodexAppServer.UserMessage(id: "m", content: CodexAppServerEngine.input(only), clientId: nil)) == only,
              "A Codex message of files alone is its files")
        let typed = ChatUserMessage.restored("Email me @nik about it\n\n@notes.md")
        check(typed.attachments.isEmpty && typed.text == "Email me @nik about it\n\n@notes.md", "Words with an @ in them stay words")
        let blind = ChatUserMessage.restored(ChatElement.line(line, picture: e) + "\nLook")
        check(blind.attachments == [ChatAttachment(path: e, kind: .element, element: element, blind: true)] && blind.text == "Look",
              "An element whose picture went as its path is that element, marked as not shown")
        let unpictured = ChatUserMessage.restored(line + "\nLook", pictures: [])
        check(unpictured.attachments == [ChatAttachment(path: "", kind: .element, element: element)], "One without its picture is the chip alone")

        // Claude Code's transcript holds the pictures' bytes.
        let png = Drawn.data(Drawn.image(64, 48), .png)!
        func record(_ object: [String: Any]) -> Substring {
            Substring(String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self))
        }
        func image(_ data: Data) -> [String: Any] {
            ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": data.base64EncodedString()]]
        }
        let lines = [
            record(["type": "user", "uuid": "u-1", "promptSource": "sdk", "sessionId": "s-1", "message": ["role": "user", "content": [
                ["type": "text", "text": line + "\nMake it blue\n\n@" + notes], image(png)]]]),
            record(["type": "user", "uuid": "m-1", "isMeta": true, "message": ["role": "user", "content": [
                ["type": "text", "text": "[Image: source: /private/tmp/claude-501/x/s-1/images/1.png]"]]]]),
            record(["type": "assistant", "uuid": "a-1", "message": ["id": "msg_1", "role": "assistant", "model": "m",
                                                                     "content": [["type": "text", "text": "Done."]]]]),
            record(["type": "user", "uuid": "u-2", "promptSource": "sdk", "message": ["role": "user", "content": [image(png)]]]),
        ]
        let kept = root.appendingPathComponent("restored", isDirectory: true)
        func users(_ events: [ChatEvent]) -> [ChatUserMessage] {
            events.compactMap { if case .user(_, let message) = $0 { message } else { nil } }
        }
        let read = users(ClaudeHistory.events(lines, folder: root.path, pictures: kept))
        let picture = read.first?.attachments.first?.path ?? ""
        check(read.count == 2 && read[0].text == "Make it blue"
              && read[0].attachments.map(\.kind) == [.element, .file] && read[0].attachments[0].element == element
              && read[0].attachments[1].path == notes && FileManager.default.contents(atPath: picture) == png
              && URL(fileURLWithPath: picture).deletingLastPathComponent().standardizedFileURL == kept.standardizedFileURL
              && mode(picture) == 0o600 && mode(kept.path) == 0o700,
              "A reopened Claude chat shows its element with its picture, kept from the transcript where only this user can read it, and its file")
        check(read.count == 2 && read[1].attachments.map(\.path) == [picture] && read[1].attachments.first?.title == "Image 1",
              "A message of a picture alone shows it, by a name of its own")
        // QA round 3: a picture in a restored Claude chat showed as a file's icon. It is a picture, and draws as itself.
        let drawn = ChatThumbnails.image(picture, edge: 640)
        check(read[1].attachments.first?.kind == .image && (picture as NSString).pathExtension == "png" && drawn?.size == CGSize(width: 64, height: 48)
              && ChatSentAttachments.fit(drawn?.size ?? .zero, in: ChatSentAttachments.one) == CGSize(width: 64, height: 48),
              "The restored picture's bubble draws the picture the transcript holds, in its own size: \(String(describing: drawn?.size))")
        let again = users(ClaudeHistory.events(lines, folder: root.path, pictures: kept))
        check(again.first?.attachments.first?.path == picture
              && (try? FileManager.default.contentsOfDirectory(atPath: kept.path))?.count == 1,
              "Read again, the same picture is the same file")
        let none = users(ClaudeHistory.events(lines, folder: root.path))
        check(none.first?.attachments.first?.path == "" && none.count == 2, "Without a place to keep them, the chips show without pictures")

        // Codex keeps the paths, as the app-server says them; one pasted as its bytes, in a data URL.
        let codexLines = [
            record(["type": "session_meta", "payload": ["id": "t-1", "cwd": root.path]]),
            record(["type": "event_msg", "payload": ["type": "turn_started", "turn_id": "turn-1"]]),
            record(["type": "event_msg", "payload": ["type": "item_completed", "turn_id": "turn-1", "item": ["type": "UserMessage", "id": "i-1", "content": [
                ["type": "text", "text": line + "\nMake it blue", "text_elements": [] as [Any]], ["type": "local_image", "path": e],
                ["type": "local_image", "path": a], ["type": "text", "text": notes]]]]]),
            record(["type": "event_msg", "payload": ["type": "task_complete", "turn_id": "turn-1"]]),
            record(["type": "event_msg", "payload": ["type": "user_message", "message": "Older", "local_images": [a],
                                                     "images": ["data:image/png;base64," + png.base64EncodedString()]]]),
        ]
        let rollout = users(CodexHistory.events(codexLines, pictures: kept))
        check(rollout.count == 2 && rollout[0].text == "Make it blue"
              && rollout[0].attachments == [ChatAttachment(path: e, kind: .element, element: element), ChatAttachment(path: a, kind: .image),
                                            ChatAttachment(path: notes, kind: .file)],
              "A reopened Codex chat shows the element as its chip, its picture and its file: \(rollout.first.map { "\($0)" } ?? "none")")
        check(rollout.count == 2 && rollout[1].attachments.map(\.path) == [a, picture], "And an older Codex's pictures, by path and by bytes")
    }

    // MARK: The composer

    static func attachmentComposer(_ root: URL) async throws {
        let engine = FakeChatEngine(harness: "claude")
        let conversation = ChatSessionController(harness: "claude", folder: root.path, model: "Qwen3-Coder-30B", permission: .ask) { _ in engine }
        func users() -> [ChatUserMessage] {
            conversation.turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message } else { nil } }
        }
        let small = root.appendingPathComponent("small.png"), big = root.appendingPathComponent("big.png"), notes = root.appendingPathComponent("notes.md")
        await conversation.attach([small, big, notes, small, root.appendingPathComponent("gone.png")])
        check(conversation.attachments.map(\.kind) == [.image, .image, .file] && conversation.attachments[0].path == small.path
              && conversation.attachments[1].name == "big.png" && conversation.attachmentNote == "gone.png is no longer there.",
              "Files chosen or dropped become chips once each, pictures made ready, and what could not be added says why")
        conversation.detach(conversation.attachments[2].id)
        check(conversation.attachments.count == 2 && conversation.attachmentNote == nil, "A chip's button takes it off, and the note goes")
        let many = (0 ..< 25).map { ChatAttachment(path: "/p/\($0).png", kind: .image) }
        conversation.add(many)
        check(conversation.attachments.count == ChatAttachments.mostPictures && conversation.attachmentNote == "A message takes at most 20 pictures.",
              "A message takes at most 20 pictures, and says so")
        conversation.attachments = []
        await conversation.attach(picture: Drawn.data(Drawn.image(80, 60), .png)!)
        check(conversation.attachments.first?.name == "Pasted Image" && conversation.attachments.first?.title == "Pasted Image"
              && conversation.attachments.first.map { FileManager.default.fileExists(atPath: $0.path) } == true,
              "A pasted picture is kept with the chat's pictures, as Pasted Image")

        // The pasteboard.
        let board = NSPasteboard(name: NSPasteboard.Name("shellstar-attach-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let png = Drawn.data(Drawn.image(40, 40), .png)!
        board.clearContents()
        board.writeObjects([small as NSURL, notes as NSURL])
        check(ChatAttachments.paste(from: board) == .files([small, notes]), "Files copied in the Finder paste as files")
        board.clearContents()
        board.setData(png, forType: .png)
        check(ChatAttachments.paste(from: board) == .picture(png), "A picture alone pastes as a picture")
        board.clearContents()
        board.setData(png, forType: .png)
        board.setString("https://example.com/cat.png", forType: .string)
        check(ChatAttachments.paste(from: board) == .picture(png), "Copy Image in a browser pastes the picture, not its address")
        board.clearContents()
        board.setData(png, forType: .png)
        board.setString("Some words from a page", forType: .string)
        check(ChatAttachments.paste(from: board) == nil, "Words with a picture beside them paste as words, as the text field does")
        board.clearContents()
        board.setString("Just words", forType: .string)
        check(ChatAttachments.paste(from: board) == nil, "Words paste into the text")

        func key(_ characters: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 9)!
        }
        let monitor = ChatPasteMonitor()
        monitor.pasteboard = { board }
        monitor.start(conversation)
        defer { monitor.stop() }
        conversation.attachments = []
        board.clearContents()
        board.setData(png, forType: .png)
        check(!monitor.takes(key("v", .command)), "Nothing is taken while the composer does not have the keyboard")
        monitor.focused = true
        check(!monitor.takes(key("v", [.command, .shift])) && !monitor.takes(key("c", .command)) && !monitor.takes(key("v", [])),
              "Only ⌘V is a paste")
        check(monitor.takes(key("v", .command)), "⌘V with a picture on the pasteboard is the attachments' paste")
        check(ChatAdding.busy(conversation), "Until the picture is ready it is on its way, and Return waits for it")
        check(await until { conversation.attachments.count == 1 } && conversation.attachments.first?.name == "Pasted Image", "And it adds the picture")
        board.clearContents()
        board.setString("words", forType: .string)
        check(!monitor.takes(key("v", .command)), "⌘V of words is left to the text field")

        // The detail area's composer stays for the next chat shown (QA round 3, bug-09): a picture went to the chat
        // first shown in it, hidden by then. It goes to the chat shown now, and a composer of a chat not shown takes
        // none, whatever its focus said last.
        let next = ChatSessionController(harness: "codex", folder: root.path, model: "m", permission: .ask) { _ in FakeChatEngine(harness: "codex") }
        var shown = conversation
        monitor.shown = { $0 === shown }
        conversation.attachments = []
        board.clearContents()
        board.setData(png, forType: .png)
        shown = next
        check(!monitor.takes(key("v", .command)), "A composer whose chat is no longer shown takes no paste")
        monitor.start(next)
        check(monitor.takes(key("v", .command)), "Once it shows the next chat, ⌘V pastes there")
        check(await until { next.attachments.count == 1 } && conversation.attachments.isEmpty,
              "The picture goes to the chat shown now, not to the one shown before: \(conversation.attachments.count)")
        // Only from the composer's own window, while it is the key one: not from Settings, say.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        check(ChatPasteMonitor.meant(pressed: nil, composer: nil) && !ChatPasteMonitor.meant(pressed: window, composer: nil)
              && !ChatPasteMonitor.meant(pressed: nil, composer: window) && !ChatPasteMonitor.meant(pressed: window, composer: window),
              "A key goes to the composer only from its own window, and only while that window is the key one")
        monitor.shown = { _ in true }
        monitor.start(conversation)

        // The model's sight decides how the pictures go.
        conversation.attachments = []
        conversation.vision = .blind
        try await conversation.send("Look", attachments: [ChatAttachment(path: small.path, kind: .image), ChatAttachment(path: notes.path, kind: .file)])
        check(await until { users().count == 1 } && users().first?.attachments.map(\.blind) == [true, false],
              "To a model that can't see, the pictures are sent marked so, and go as their paths")
        conversation.vision = .sees
        try await conversation.send("Again", attachments: [ChatAttachment(path: small.path, kind: .image)])
        check(await until { users().count == 2 } && users().last?.attachments.map(\.blind) == [false], "To one that sees, as pictures")
        // Mistral Vibe gives a model pictures only where its settings say it sees: to one nothing says of, it sent
        // "[Image]" and the picture was lost without a word (QA round 3, L12).
        let vibe = ChatSessionController(harness: "vibe", folder: root.path, model: "demo-model", permission: .ask) { _ in FakeChatEngine(harness: "vibe") }
        vibe.vision = .unknown
        check(vibe.sight == .blind && vibe.blindness == "Mistral Vibe gives pictures only to a model known to see them. They go as their file paths.",
              "Vibe's pictures go as their paths to a model not known to see, and the composer says why: \(vibe.blindness ?? "nothing")")
        vibe.vision = .sees
        check(vibe.sight == .sees && vibe.blindness == nil, "To a model known to see, as pictures")
        vibe.vision = .blind
        check(vibe.sight == .blind && vibe.blindness == ChatAttachmentWords.blind("demo-model"), "To one known not to, the model's own note")
        conversation.vision = .unknown
        check(conversation.sight == .unknown && conversation.blindness == nil, "Another harness gives them to a model nothing says of")
        conversation.vision = .sees

        // Dropped on a chat in the Chat view, files go with the message; in its terminal they are typed.
        let chat = OpenChat.still(folder: root.path, model: "Qwen3-Coder-30B", tool: "claude", mode: .resume, phase: .running)
        chat.enterChat(conversation, resting: true)
        conversation.attachments = []
        let draft = conversation.draft
        check(chat.drop([small, notes]), "A drop on the Chat view is taken")
        check(await until { conversation.attachments.count == 2 } && conversation.draft == draft, "As attachments, not as words in the draft")
        _ = chat.leaveChat()
        conversation.attachments = []
        await conversation.stop()
    }

    // MARK: Accessibility

    /// VoiceOver reaches a sent message's words and each of its attachments, a chip can be taken off without its small
    /// button, and what a paste added is said.
    static func attachmentAccessible(_ root: URL) async throws {
        let small = root.appendingPathComponent("small.png").path, notes = root.appendingPathComponent("notes.md").path
        check(ChatAttachmentWords.spoken(ChatAttachment(path: small, kind: .image), blind: true) == "Picture small.png, not shown to the model"
              && ChatAttachmentWords.spoken(ChatAttachment(path: notes, kind: .file)).hasPrefix("File notes.md, MD · ")
              && ChatAttachmentWords.added([ChatAttachment(path: small, kind: .image), ChatAttachment(path: "/k/b.png", kind: .image),
                                            ChatAttachment(path: notes, kind: .file)]) == "Added 2 pictures and a file"
              && ChatAttachmentWords.added([ChatAttachment(path: small, kind: .image)]) == "Added Picture small.png",
              "VoiceOver says what a chip is, that a picture is not shown to a model that can't see, and what a paste added")

        // SwiftUI builds its tree of elements once something asks for it, as VoiceOver does.
        let enhanced = "AXEnhancedUserInterface"
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: enhanced)
        defer { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: false), with: enhanced) }
        func elements(_ item: Any, depth: Int = 0) -> [NSObject] {
            guard depth < 60, let object = item as? NSObject else { return [] }
            let node = unsafeBitCast(object, to: AttachmentAccessibility.self)
            let children = object.responds(to: #selector(AttachmentAccessibility.accessibilityChildren)) ? node.accessibilityChildren?() ?? [] : []
            return [object] + children.flatMap { elements($0, depth: depth + 1) }
        }
        // A text's words are its value.
        func labels(_ window: NSWindow) -> [String] {
            elements(window).map { object in
                let node = unsafeBitCast(object, to: AttachmentAccessibility.self)
                let label = object.responds(to: #selector(AttachmentAccessibility.accessibilityLabel)) ? node.accessibilityLabel?() ?? nil : nil
                let value = object.responds(to: #selector(AttachmentAccessibility.accessibilityValue)) ? node.accessibilityValue?() ?? nil : nil
                return label.flatMap { $0.isEmpty ? nil : $0 } ?? (value as? String) ?? ""
            }.filter { !$0.isEmpty }
        }
        func shown(_ view: some View, _ size: CGSize) async throws -> NSWindow {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(250))
            return window
        }
        let message = ChatUserMessage(text: "Make it blue", attachments: [ChatAttachment(path: small, kind: .image),
                                                                          ChatAttachment(path: notes, kind: .file)])
        let bubble = try await shown(ChatUserBubble(message: message, folder: root.path), CGSize(width: 600, height: 400))
        defer { bubble.close() }
        let said = labels(bubble)
        check(said.contains("Your message") && said.contains("Make it blue") && said.contains("Picture small.png") && said.contains { $0.hasPrefix("File notes.md") },
              "A sent message is its words and each attachment apart, which VoiceOver can open: \(said)")

        var removed = 0
        let chip = try await shown(ChatAttachmentChip(attachment: ChatAttachment(path: notes, kind: .file), open: {}, remove: { removed += 1 }),
                                   CGSize(width: 300, height: 80))
        defer { chip.close() }
        let actions = elements(chip).flatMap { object in
            object.responds(to: #selector(AttachmentAccessibility.accessibilityCustomActions))
                ? unsafeBitCast(object, to: AttachmentAccessibility.self).accessibilityCustomActions?() ?? [] : []
        }
        let remove = actions.first { $0.name == "Remove" }
        _ = remove?.handler?()
        check(remove != nil && removed == 1, "A chip on the composer can be taken off by VoiceOver: \(actions.map { $0.name })")

        func alpha(_ color: Color, _ name: NSAppearance.Name) -> CGFloat {
            var alpha: CGFloat = -1
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance { alpha = NSColor(color).usingColorSpace(.sRGB)?.alphaComponent ?? -1 }
            return alpha
        }
        // AppKit makes no appearance of Increase Contrast by its name (it gives Aqua), so only the usual one is seen here:
        // the colours ask for the high-contrast names by `bestMatch`, as the system's own do.
        check(abs(alpha(Color(nsColor: ChatColumn.line.usual), .aqua) - 0.11) < 0.01 && abs(alpha(Color(nsColor: ChatColumn.line.usual), .darkAqua) - 0.11) < 0.01
              && alpha(ChatColumn.edge, .aqua) == 0 && alpha(ChatColumn.edge, .darkAqua) == 0,
              "Without Increase Contrast the lines look as they did, and a bubble has none")
    }

    /// A drop on the composer's text field, while it has the keyboard: its editor takes files, links and pictures as
    /// words, and the composer's catcher in front of it takes them as attachments. Words dragged in still go to the text.
    static func attachmentDropping(_ root: URL) async throws {
        let state = PickerState(store: Store(root.appendingPathComponent("dropping")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert,
                                engines: { _, _ in FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }) })
        state.projects = [Project(path: root.path, time: 1_700_000_000)]
        state.path = root.path
        let chat = OpenChat.still(folder: root.path, model: "m", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        let engine = FakeChatEngine(harness: "claude")
        let conversation = ChatSessionController(harness: "claude", folder: root.path, model: "m", permission: .ask) { _ in engine }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 220), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let composer = NSHostingView(rootView: ChatComposer(state: state, chat: chat, conversation: conversation))
        composer.frame = NSRect(x: 0, y: 0, width: 640, height: 220)
        window.contentView = composer
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let end = Date().addingTimeInterval(2)
        while !all(composer).contains(where: { $0 is NSTextField }), Date() < end {
            composer.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard let field = all(composer).first(where: { ($0 as? NSTextField)?.isEditable == true }) else {
            check(false, "The composer has a text field"); return
        }
        window.makeFirstResponder(field)
        try? await Task.sleep(for: .milliseconds(50))
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { check(false, "The field is being edited"); return }
        check(editor.registeredDraggedTypes.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")),
              "The field's editor takes files itself, as their paths: so a drop must not reach it")

        // Where a drop goes is AppKit's to say: the frontmost view under the pointer that takes one of its kinds.
        let selector = NSSelectorFromString("_hitTest:dragTypes:")
        guard let frame = window.contentView?.superview, NSView.instancesRespond(to: selector),
              let method = class_getMethodImplementation(NSView.self, selector) else {
            check(false, "AppKit no longer finds a drop's view as it did"); return
        }
        typealias Find = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSPoint>, NSSet) -> AnyObject?
        let find = unsafeBitCast(method, to: Find.self)
        let middle = editor.convert(NSPoint(x: editor.bounds.midX, y: editor.bounds.midY), to: nil)
        func target(_ types: [String]) -> NSView? {
            var point = frame.convert(middle, from: nil)
            return find(frame, selector, &point, NSSet(array: types)) as? NSView
        }
        // As the Finder and a browser's page give them.
        let finder = ["public.file-url", "NSFilenamesPboardType", "com.apple.finder.node", "public.utf8-plain-text", "NSStringPboardType"]
        let picture = ["public.png", "Apple PNG pasteboard type", "public.url", "Apple URL pasteboard type", "public.utf8-plain-text"]
        let words = ["public.utf8-plain-text", "NSStringPboardType", "public.rtf", "NeXT Rich Text Format v1.0 pasteboard type"]
        let caught = target(finder)
        check(caught is ChatDropCatcher.Catcher && target(picture) is ChatDropCatcher.Catcher,
              "A file or a picture dropped on the text field goes to the composer's attachments, not into the text")
        check(target(words) === editor, "Words dragged onto it go into the text")
        check(composer.window?.contentView?.superview?.hitTest(frame.convert(middle, from: nil)) === editor, "A click still goes to the field")

        // The drop itself.
        let board = NSPasteboard(name: NSPasteboard.Name("shellstar-drop-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let small = root.appendingPathComponent("small.png")
        board.clearContents()
        board.writeObjects([small as NSURL])
        guard let catcher = caught as? ChatDropCatcher.Catcher else { return }
        let draft = conversation.draft
        let drag = Drag(board, at: middle, in: window)
        check(catcher.draggingEntered(drag) == .copy && catcher.performDragOperation(drag), "The composer takes the file")
        check(await until { conversation.attachments.map(\.path) == [small.path] } && conversation.draft == draft,
              "As an attachment, and the text stays as it was")
        conversation.attachments = []
        board.clearContents()
        board.setData(Drawn.data(Drawn.image(30, 30), .png)!, forType: .png)
        board.setString("https://example.com/cat.png", forType: .string)
        check(catcher.performDragOperation(Drag(board, at: middle, in: window)), "A picture from a page is taken")
        check(await until { conversation.attachments.first?.name == "Dropped Image" }, "As a picture of its own")
        conversation.attachments = []
        board.clearContents()
        board.setString("words", forType: .string)
        check(catcher.draggingEntered(Drag(board, at: middle, in: window)) == [], "Words are not the composer's to take")
        await conversation.stop()
    }

    /// A drag as AppKit hands one to the view under it.
    @MainActor final class Drag: NSObject, @preconcurrency NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingLocation: NSPoint
        let draggingDestinationWindow: NSWindow?
        init(_ pasteboard: NSPasteboard, at point: NSPoint, in window: NSWindow) {
            draggingPasteboard = pasteboard
            draggingLocation = point
            draggingDestinationWindow = window
        }
        var draggingSourceOperationMask: NSDragOperation { .copy }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                    searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    // MARK: The engines

    static func attachmentEngines(_ root: URL) async throws {
        let picture = root.appendingPathComponent("small.png").path, notes = root.appendingPathComponent("notes.md").path
        let element = ChatElement(line: #"[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login]"#, label: #"button "Sign In""#, host: "localhost:5173")
        let wire = ClaudeWire()
        let engine = ClaudeStreamEngine { _, _ in wire.link() }
        try await engine.start(ChatStart(folder: root.path, model: "m", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Match this", attachments: [
            ChatAttachment(path: picture, kind: .element, element: element), ChatAttachment(path: picture, kind: .image, blind: true),
            ChatAttachment(path: notes, kind: .file)]))
        let bytes = try Data(contentsOf: URL(fileURLWithPath: picture)).base64EncodedString()
        let line = wire.written.last { $0["type"]?.string == "user" }
        check(line?["message"]?["content"] == .array([
            .object(["type": .string("text"), "text": .string(element.line + "\nMatch this\n[Image: \(picture)]\n\n@\(notes)")]),
            .object(["type": .string("image"), "source": .object(["type": .string("base64"), "media_type": .string("image/png"), "data": .string(bytes)])]),
        ]), "Claude Code gets the element's line before the words and its picture as an image block, a picture the model can't see as its path, and a file as a mention")
        await engine.stop()
    }

    /// The same message by the message builder of every engine: each kind of attachment, as the model sees it and as one
    /// that can't, says as much to Claude Code, Codex, the ACP agents and Pi. A kind that is added has to be added here.
    static func attachmentEveryEngine(_ root: URL) async throws {
        let picture = root.appendingPathComponent("small.png").path, notes = root.appendingPathComponent("notes.md").path
        let element = ChatElement(line: #"[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login]"#, label: #"button "Sign In""#, host: "localhost:5173")
        /// What a model is told: the words, how many pictures it is shown, and the files that are named to it.
        struct Told: Equatable { var words = "", pictures = 0, files: [String] = [] }
        let note = ChatLineNote(path: "/p/cart.ts", lines: [.init(text: "let a = 1")], place: .lines(3, 3), words: "Why?")
        func samples(_ kind: ChatAttachment.Kind) -> [(name: String, attachment: ChatAttachment, told: Told)] {
            switch kind {
            case .note: [("a note on a line", ChatAttachment(note), Told(words: "[My note on /p/cart.ts, line 3]\n    `let a = 1`\n  Why?\n\nLook"))]
            case .image:
                [("a picture", ChatAttachment(path: picture, kind: .image), Told(words: "Look", pictures: 1)),
                 ("a picture the model can't see", ChatAttachment(path: picture, kind: .image, blind: true), Told(words: "Look\n[Image: \(picture)]"))]
            case .file:
                [("a file", ChatAttachment(path: notes, kind: .file), Told(words: "Look", files: [notes]))]
            case .element:
                [("an element", ChatAttachment(path: picture, kind: .element, element: element), Told(words: element.line + "\nLook", pictures: 1)),
                 ("an element for a model that can't see", ChatAttachment(path: picture, kind: .element, element: element, blind: true),
                  Told(words: ChatElement.line(element.line, picture: picture) + "\nLook")),
                 ("an element without a picture", ChatAttachment(path: "", kind: .element, element: element), Told(words: element.line + "\nLook"))]
            }
        }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: picture)).base64EncodedString()
        /// The words without the mentions of files after them, `@` and a path, which go with the files.
        func split(_ text: String) -> Told {
            var lines = text.components(separatedBy: "\n"), told = Told()
            while let last = lines.last, last.hasPrefix("@") || last.isEmpty {
                if !last.isEmpty { told.files.insert(URL(fileURLWithPath: String(last.dropFirst()), relativeTo: root).path, at: 0) }
                lines.removeLast()
            }
            told.words = lines.joined(separator: "\n")
            return told
        }
        let wire = ClaudeWire()
        let claude = ClaudeStreamEngine { _, _ in wire.link() }
        try await claude.start(ChatStart(folder: root.path, model: "m", permission: .ask))
        var agent = Acp.Agent()
        agent.images = true
        let engines: [(name: String, told: (ChatUserMessage) async throws -> Told)] = [
            ("Claude Code", { message in
                try await claude.send(message)
                let content = wire.written.last { $0["type"]?.string == "user" }?["message"]?["content"]
                var told = split(content?.string ?? content?.array?.first { $0["type"]?.string == "text" }?["text"]?.string ?? "")
                told.pictures = (content?.array ?? []).count { $0["source"]?["data"]?.string == bytes }
                return told
            }),
            ("Codex", { message in
                var told = Told(), texts: [String] = []
                for part in CodexAppServerEngine.input(message) {
                    switch part {
                    case .text(let text): texts.append(text)
                    case .localImage(let path): told.pictures += path == picture ? 1 : 0
                    default: texts.append("\(part)")
                    }
                }
                told.words = texts.first ?? ""
                told.files = Array(texts.dropFirst())
                return told
            }),
            ("ACP", { message in
                var told = Told()
                for block in try AcpEngine.prompt(message, agent: agent) {
                    switch block["type"]?.string {
                    case "text"?:
                        var lines = (block["text"]?.string ?? "").components(separatedBy: "\n")
                        told.files = ChatFileWords.taken(from: &lines)
                        told.words = lines.joined(separator: "\n")
                    case "image"?: told.pictures += block["data"]?.string == bytes ? 1 : 0
                    default: told.files.append("another kind of block")
                    }
                }
                return told
            }),
            ("Pi", { message in
                let fields = try PiRpcEngine.prompt(message, folder: root.path)
                var told = split(fields["message"]?.string ?? "")
                told.pictures = (fields["images"]?.array ?? []).count { $0["data"]?.string == bytes }
                return told
            }),
        ]
        for kind in [ChatAttachment.Kind.image, .file, .element, .note] {
            for sample in samples(kind) {
                for engine in engines {
                    let told = try await engine.told(ChatUserMessage(text: "Look", attachments: [sample.attachment]))
                    check(told == sample.told, "\(engine.name) is told of \(sample.name) as every harness is: \(told)")
                }
            }
        }
        await claude.stop()
    }

    // MARK: Point at Element in the Chat view

    static func attachmentPointing(_ root: URL) async throws {
        let pick = PagePick(element: PageElement(ref: "t1:e7", role: "button", name: "Sign In"), text: nil, selector: "#signin",
                            url: "http://localhost:5173/login", title: "Login")
        let chip = BrowserPickLayer.attachment(pick, picture: "/k/e.png")
        check(chip.kind == .element && chip.path == "/k/e.png" && chip.title == #"button "Sign In""#
              && chip.element == ChatElement(line: #"[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login]"#, label: #"button "Sign In""#,
                                             host: "localhost:5173", ref: "t1:e7", selector: "#signin", page: "localhost:5173/login"),
              "The chip has the line a terminal gets, without its space, the element's name, the page's host, its ref, selector and page")
        let file = BrowserPickLayer.attachment(PagePick(element: PageElement(ref: "", role: "heading", name: "Docs"), text: nil, selector: nil,
                                                        url: "file:///Users/someone/site/index.html", title: "Docs"), picture: nil)
        check(file.element?.host == "index.html" && file.element?.ref == nil && file.path.isEmpty && file.element?.page == "/Users/someone/site/index.html",
              "A file's page is named by the file, and an element without a ref has none")
        check(ChatAttachmentWords.details(chip.element!) == "button \"Sign In\"\nRef t1:e7 · Selector #signin\nlocalhost:5173/login",
              "Over the chip: what the element is, its ref and selector, and the page")

        // The click, in a chat that is in the Chat view.
        let hub = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: root.path, model: "mini", tool: "claude", phase: .running, title: "Fix the login")
        hub.start(store: Store(root.appendingPathComponent("config", isDirectory: true)), helper: nil, resources: nil, chats: { [chat] in [chat] })
        defer { hub.stop() }
        let tab = hub.tab(for: chat)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = BrowserPageContainer(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = container
        defer {
            container.release()
            window.close()
        }
        container.show(tab, chat: chat, hub: hub, label: "Claude Code")
        guard let layer = container.pickLayer else { return check(false, "The page has a layer for pointing") }
        final class Taken { var chips: [ChatAttachment] = []; var lines: [String] = [] }
        let taken = Taken()
        layer.inChat = { _ in true }
        layer.attach = { _, attachment in taken.chips.append(attachment); return true }
        layer.insert = { _, line in taken.lines.append(line); return true }
        tab.webView.loadHTMLString(ScriptFixtures.login, baseURL: URL(string: "http://localhost:5173/login")!)
        check(await until { hub.pointable(chat.id) && !tab.webView.isLoading }, "The page is there")
        _ = await pickUntil { (try? await PageScripts.inspect(tab, at: CGPoint(x: 80, y: 40), keep: false))??.element.name == "Sign In" }
        hub.point(chat, true)
        check(await until { layer.active }, "Pointing starts")
        let web = tab.webView, zoom = web.pageZoom * web.magnification
        let place = web.convert(NSPoint(x: 80 * zoom, y: web.isFlipped ? 40 * zoom : web.bounds.height - 40 * zoom), to: nil)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        layer.mouseDown(with: down)
        layer.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!)
        check(await until { taken.chips.count == 1 } && taken.lines.isEmpty, "A click in the Chat view puts a chip on the composer, and types nothing")
        let element = taken.chips.first
        let size = element.flatMap { Drawn.size($0.path) }
        check(element?.element?.line == #"[Browser: button "Sign In" [e1] · #signin · localhost:5173/login]"# && element?.element?.host == "localhost:5173"
              && element?.title == #"button "Sign In""#, "The chip names the button with its ref, selector and page")
        check(element.map { URL(fileURLWithPath: $0.path).deletingLastPathComponent().standardizedFileURL } == ChatAttachments.folder.standardizedFileURL
              && mode(element?.path ?? "") == 0o600
              && hub.groups[chat.id]?.frontRecord.flatMap({ hub.recalled($0, "e1") }).map { box in
                  size.map { abs(Double($0.0) - (box.width + 16)) <= 2 && abs(Double($0.1) - (box.height + 16)) <= 2 } == true } == true,
              "With a picture of the button and its margin, without Option, kept with the chat's pictures: \(String(describing: size))")
        check(hub.picking.isEmpty, "And the pointing is over")
    }
}

// MARK: Pictures

extension Tests {
    /// The composer with chips of every kind over its text, a sent message with a picture, and the same for a model that
    /// can't see pictures, with a message of several pictures, a file and an element.
    static func renderChatAttachments(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let fm = FileManager.default
        let folder = state.projects.first { $0.path.hasSuffix("/coffee-store") }?.path ?? state.projects[0].path
        let files = fm.temporaryDirectory.appendingPathComponent("shellstar-render-attachments-\(getpid())", isDirectory: true)
        try? fm.removeItem(at: files)
        try fm.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: files) }
        let landing = files.appendingPathComponent("Landing page.png"), evening = files.appendingPathComponent("Evening.png")
        let button = files.appendingPathComponent("element.png"), brief = files.appendingPathComponent("Brand brief.pdf")
        try Drawn.landing().write(to: landing)
        try Drawn.evening().write(to: evening)
        try Drawn.button().write(to: button)
        Drawn.pdf(brief)
        let element = ChatAttachment(path: button.path, kind: .element, element: ChatElement(
            line: #"[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login]"#, label: #"button "Sign In""#, host: "localhost:5173",
            ref: "t1:e7", selector: "#signin", page: "localhost:5173/login"))

        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
            .environment(\.appearsActive, true))
        func spin(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        }
        let index = state.catalog.models.firstIndex { $0.id == large }
        func chat(_ message: String, _ attachments: [ChatAttachment], vision: ChatVision, reply: String) -> (OpenChat, ChatSessionController) {
            let engine = FakeChatEngine(harness: "claude")
            let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, title: message)
            chat.note(session: "5e2a7c1d-3b4f-4c6d-8e9f-0a1b2c3d4e5f")
            terminals.add(chat)
            let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, permission: .acceptEdits, session: chat.session) { _ in engine }
            chat.enterChat(conversation, resting: false)
            conversation.load(nil)
            conversation.vision = vision
            Task { try? await conversation.send(message, attachments: attachments) }
            spin { conversation.status == .working }
            Task {
                await engine.say(.text(id: "reply", reply))
                await engine.say(.turnEnded(.endTurn, usage: ChatUsage(input: 900, cachedInput: 21_000, output: 140, context: 31 * 1024, window: 128 * 1024)))
            }
            spin { conversation.status == .idle && conversation.turns.last?.stop != nil }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            return (chat, conversation)
        }

        if let index { state.catalog.models[index].vision = true }
        let (seeing, sees) = chat("This is how the landing page looks now. The hero feels heavy.", [ChatAttachment(path: landing.path, kind: .image)],
                                  vision: .sees, reply: "The hero's headline is 72 pt on a busy gradient, so the two fight for attention. I'd drop the headline to 56 pt, give the picture more room and keep one call to action.")
        sees.add([ChatAttachment(path: evening.path, kind: .image), ChatAttachment(path: landing.path, kind: .image, name: "Landing page.png"),
                  ChatAttachment(path: brief.path, kind: .file), element])
        state.show(seeing)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        // Words typed once the field has the keyboard, which would select words it had as it took it.
        sees.draft = "Make the hero calmer like this photo, and give every button the style of the one I pointed at."
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        try render(window, "ChatView-Attachments-" + suffix, chatViewSize)
        check(sees.vision == .sees && sees.attachments.count == 4 && seeing.surface == .chat,
              "The composer holds two pictures, a file and an element, for a model that sees · " + suffix)
        terminals.close(seeing)

        if let index { state.catalog.models[index].vision = false }
        let (blindChat, blind) = chat("Here's the brief, the page and the button I mean.", ChatSessionController.seen([
            ChatAttachment(path: landing.path, kind: .image), ChatAttachment(path: evening.path, kind: .image), element,
            ChatAttachment(path: brief.path, kind: .file)], by: .blind), vision: .blind,
                                      reply: "I can't see pictures with this model, but I have their paths. From the brief: warm colours, one call to action, and the button as the page has it.")
        blind.add([ChatAttachment(path: evening.path, kind: .image)])
        blind.attachmentNote = nil
        state.show(blindChat)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        blind.draft = "Use the photo for the hero."
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        try render(window, "ChatView-AttachmentsBlind-" + suffix, chatViewSize)
        check(blind.vision == .blind, "A model that can't see pictures is known as one · " + suffix)
        terminals.close(blindChat)
        if let index { state.catalog.models[index].vision = nil }
        state.select(state.projects[0])
    }
}

/// What the checks ask of an element of the accessibility tree that SwiftUI builds.
@objc private protocol AttachmentAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityLabel() -> String?
    @objc optional func accessibilityValue() -> Any?
    @objc optional func accessibilityCustomActions() -> [NSAccessibilityCustomAction]?
}
