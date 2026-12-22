import CryptoKit
import Darwin
import Foundation

// Undo a Turn, tried on folders and turns made up at random: a folder of odd names, links, modes and rules, a turn that
// does anything to it, sometimes the person beside it, and then Undo and Redo. What is on the disk is read here with
// plain calls, never with the code under test.
//
//     SHELLSTAR_TEST_ONLY=undo SHELLSTAR_FUZZ=3000 build/SwiftTests        that many rounds
//     SHELLSTAR_TEST_ONLY=undo SHELLSTAR_FUZZ_SEED=<seed> build/SwiftTests  the round that failed, alone

/// Numbers that a seed says all of.
struct UndoDice: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func roll(_ sides: Int) -> Int { Int(next() % UInt64(max(1, sides))) }
    mutating func one(in chance: Int) -> Bool { roll(chance) == 0 }
    mutating func pick<T>(_ all: [T]) -> T { all[roll(all.count)] }
}

/// What is on the disk, by plain calls: every name below a folder, with its kind, its mode, what it holds or points at,
/// and which file it is.
struct UndoDisk: Equatable {
    struct Thing: Equatable, CustomStringConvertible {
        var kind: Character
        var mode: UInt16
        var holds: Data
        var number: UInt64
        static func == (a: Thing, b: Thing) -> Bool { a.kind == b.kind && a.mode == b.mode && a.holds == b.holds }
        var description: String { "\(kind) \(String(mode, radix: 8)) \(holds.count) bytes \(SHA256.hash(data: holds).prefix(3).map { String(format: "%02x", $0) }.joined())" }
    }
    var things: [[UInt8]: Thing] = [:]

    /// `except` leaves out a name and what is below it, wherever it is.
    init(_ folder: String, except: Set<String> = [".DS_Store"]) { read(folder, [], except) }
    private mutating func read(_ folder: String, _ below: [UInt8], _ except: Set<String>) {
        // A closed folder is opened to look into it, and closed again.
        var info = stat()
        guard lstat(folder, &info) == 0 else { return }
        let closed = info.st_mode & 0o500 != 0o500
        if closed { chmod(folder, 0o700) }
        defer { if closed { chmod(folder, info.st_mode & 0o7777) } }
        guard let open = opendir(folder) else { return }
        var names: [[UInt8]] = []
        while let entry = readdir(open) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: UInt8.self, capacity: Int(entry.pointee.d_namlen)) { Array(UnsafeBufferPointer(start: $0, count: Int(entry.pointee.d_namlen))) } }
            if name != [0x2E], name != [0x2E, 0x2E] { names.append(name) }
        }
        closedir(open)
        for name in names {
            let text = String(decoding: name, as: UTF8.self)
            if except.contains(text) { continue }
            let path = folder + "/" + text, own = below.isEmpty ? name : below + [0x2F] + name
            guard lstat(path, &info) == 0 else { continue }
            let mode = UInt16(info.st_mode & 0o7777)
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                things[own] = Thing(kind: "d", mode: mode, holds: Data(), number: info.st_ino)
                read(path, own, except)
            case S_IFLNK:
                var target = [UInt8](repeating: 0, count: 2048)
                let count = readlink(path, &target, target.count)
                things[own] = Thing(kind: "l", mode: 0, holds: Data(target.prefix(max(0, count))), number: info.st_ino)
            case S_IFREG:
                if mode & 0o400 == 0 { chmod(path, mode_t(mode | 0o400)) }
                let holds = fm.contents(atPath: path) ?? Data("unread".utf8)
                if mode & 0o400 == 0 { chmod(path, mode_t(mode)) }
                things[own] = Thing(kind: "f", mode: mode, holds: holds, number: info.st_ino)
            default:
                things[own] = Thing(kind: "o", mode: mode, holds: Data(), number: info.st_ino)
            }
        }
    }
    subscript(_ path: [UInt8]) -> Thing? { things[path] }
    /// In words, what differs between this and another, for a failure.
    func against(_ other: UndoDisk) -> String {
        Set(things.keys).union(other.things.keys).sorted { $0.lexicographicallyPrecedes($1) }.filter { things[$0] != other.things[$0] }.prefix(12)
            .map { "\(String(decoding: $0, as: UTF8.self).debugDescription): \(things[$0].map { "\($0)" } ?? "none") | \(other.things[$0].map { "\($0)" } ?? "none")" }.joined(separator: "\n    ")
    }
}

/// One made-up folder, its turn, and what is to hold after its undo.
struct UndoRound {
    let seed: UInt64
    var dice: UndoDice
    let base: URL
    var project: String { base.path + "/repo" + (inner ? "/packages/app" : "") }
    var top: String { base.path + "/repo" }
    let git: Bool, inner: Bool
    var log: [String] = []

    static let names = ["a", "b.txt", "main.swift", "README.md", "Case", "CASE.txt", "with space", " lead", "trail ", "-dash", "--stdin", "new\nline", "tab\there", "quo\"te", "back\\slash",
                        "st*r", "[b]", "?", ":(top)x", "#hash", "!bang", "$HOME", "`x`", "č", "c\u{30C}", "ß", "Σ", "ς", "日本語", "👩‍👩‍👧", "é", "e\u{301}x", "..x", "...", ".hidden", "HEAD",
                        "index.lock", ".gitkeep", ".gitattributes", "file.log", "note.tmp", "{}", "~", "%s", "a\u{7f}b", String(repeating: "n", count: 255), String(repeating: "ž", count: 127)]
    static let folders = ["src", "Src", "lib", "a", "deep", "with space", "dist", "node_modules", "ž", "out", "logs", "Case", "vendor", "x", "-r"]
    static let secrets = [".env", ".env.local", ".ENV", "server.pem", "x.key", "id_rsa", "aws-credentials.json", ".npmrc", ".env.example"]

    init(seed: UInt64, base: URL) {
        self.seed = seed
        self.base = base
        dice = UndoDice(seed)
        git = !dice.one(in: 4)
        inner = git && dice.one(in: 5)
    }

    /// Something of the folder that the rules of never copying can apply to: git may ignore it, its name says secret,
    /// it is large, or it is in a repository of its own. It has to be left as it is or be put back as it was.
    static func free(_ path: [UInt8]) -> Bool {
        let parts = String(decoding: path, as: UTF8.self).split(separator: "/").map { $0.lowercased() }
        return parts.contains { part in
            part.hasSuffix(".log") || part.hasSuffix(".tmp") || ["logs", "dist", "node_modules", "out", "vendor"].contains(part) || part.hasPrefix("big")
                || part != ".env.example" && (part.hasPrefix(".env") || part.hasSuffix(".pem") || part.hasSuffix(".key") || part.hasPrefix("id_") || part.contains("credentials") || part == ".npmrc")
        }
    }

    /// The folders of the project that are repositories of their own, wherever they were moved to.
    func inside() -> [String] {
        all("d").map { String(decoding: $0, as: UTF8.self) }.filter { fm.fileExists(atPath: project + "/" + $0 + "/.git") }
    }

    // MARK: Making things

    func all(_ wanted: Character? = nil) -> [[UInt8]] {
        UndoDisk(project, except: [".git", ".DS_Store"]).things.filter { wanted == nil || $0.value.kind == wanted! }.map(\.key).sorted { $0.lexicographicallyPrecedes($1) }
    }
    private func at(_ path: [UInt8]) -> String { project + "/" + String(decoding: path, as: UTF8.self) }
    mutating func contents() -> Data {
        switch dice.roll(9) {
        case 0: return Data()
        case 1: return Data("one\r\ntwo\r\n".utf8)
        case 2: return Data((0 ..< dice.roll(600)).map { _ in UInt8(truncatingIfNeeded: dice.next()) })
        case 3: return Data("$Id$\nmixed\r\nlines\n".utf8)
        case 4: return Data([0xFF, 0xFE, 0x41, 0x00, 0x0A, 0x00])
        default: return Data((0 ..< (1 + dice.roll(30))).map { _ in "line \(dice.roll(50))" }.joined(separator: "\n").utf8)
        }
    }
    mutating func rules() -> Data {
        Data((["*.log\n", "*.tmp\n", "logs/\n", "dist\n", "node_modules/\n", "out/\n", "!.env\n!*.pem\n", "!keep.log\n", "# nothing\n"].filter { _ in dice.one(in: 2) }).joined().utf8)
    }
    mutating func mode() -> mode_t { dice.pick([0o644, 0o644, 0o644, 0o755, 0o600, 0o640, 0o444, 0o777, 0o400, 0o711]) }
    /// A folder to make something in, by a path that ends in a slash or is empty. Never closed to writing.
    mutating func folder() -> String {
        let all = all("d").map { String(decoding: $0, as: UTF8.self) }.filter { access(project + "/" + $0, W_OK | X_OK) == 0 && $0.utf8.count < 400 }
        return all.isEmpty || dice.one(in: 3) ? "" : dice.pick(all) + "/"
    }
    mutating func file(_ path: String) {
        var info = stat()
        let whole = project + "/" + path
        if lstat(whole, &info) == 0, info.st_mode & S_IFMT != S_IFREG { return }
        let name = (path as NSString).lastPathComponent, holds = name == ".gitignore" ? rules() : name == ".gitattributes" ? Data("* text=auto eol=crlf filter=mark working-tree-encoding=UTF-16 ident\n".utf8) : contents()
        let file = open(whole, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard file >= 0 else { return }
        _ = holds.withUnsafeBytes { write(file, $0.baseAddress, $0.count) }
        close(file)
    }
    mutating func name() -> String {
        dice.one(in: 7) ? dice.pick(Self.secrets) : dice.one(in: 8) ? ".gitignore" : dice.pick(Self.names)
    }

    /// Does one thing to the folder, as a turn or the person might.
    mutating func act() {
        let files = all("f"), folders = all("d"), links = all("l")
        func text(_ path: [UInt8]) -> String { String(decoding: path, as: UTF8.self) }
        func parent(_ path: String) -> String { let up = (path as NSString).deletingLastPathComponent; return up.isEmpty ? "" : up + "/" }
        switch dice.roll(20) {
        case 0 ... 4 where !files.isEmpty:
            let path = text(dice.pick(files)), how = dice.roll(4)
            log.append("edit \(path.debugDescription) \(how)")
            var info = stat()
            lstat(project + "/" + path, &info)
            if info.st_mode & 0o200 == 0 { chmod(project + "/" + path, (info.st_mode & 0o7777) | 0o200) }
            if how == 0 {
                // As an editor does it: a new file, renamed over the old one.
                let spare = parent(path) + "swap~"
                file(spare)
                rename(project + "/" + spare, project + "/" + path)
            } else { file(path) }
            if info.st_mode & 0o200 == 0 { chmod(project + "/" + path, info.st_mode & 0o7777) }
        case 5 ... 7:
            let path = folder() + name()
            log.append("make \(path.debugDescription)")
            file(path)
            var info = stat()
            if dice.one(in: 3), lstat(project + "/" + path, &info) == 0, info.st_mode & S_IFMT == S_IFREG { chmod(project + "/" + path, mode()) }
        case 8 where !files.isEmpty, 9 where !files.isEmpty:
            let path = text(dice.pick(files))
            log.append("delete \(path.debugDescription)")
            unlink(project + "/" + path)
        case 10:
            let path = folder() + dice.pick(Self.folders)
            log.append("folder \(path.debugDescription)")
            // Not where a link is, which would take the file out of the project.
            if mkdir(project + "/" + path, dice.pick([0o755, 0o755, 0o700, 0o750, 0o775])) != 0, links.contains(where: { plain(text($0)) == plain(path) }) { return }
            if !dice.one(in: 3) { file(path + "/" + name()) }
        case 11 where !folders.isEmpty:
            let path = text(dice.pick(folders))
            log.append("delete folder \(path.debugDescription)")
            for inside in folders where text(inside) == path || text(inside).hasPrefix(path + "/") { chmod(at(inside), 0o755) }
            try? fm.removeItem(atPath: project + "/" + path)
        case 12, 13:
            let things = files + folders + links
            if things.isEmpty { return }
            let old = text(dice.pick(things)), last = (old as NSString).lastPathComponent
            // Sometimes only the letters change, and sometimes it goes elsewhere.
            let new = dice.one(in: 3) ? parent(old) + (last.uppercased() == last ? last.lowercased() : last.uppercased()) : folder() + dice.pick(Self.names + Self.folders)
            log.append("rename \(old.debugDescription) \(new.debugDescription)")
            guard !new.hasPrefix(old + "/"), new.utf8.count < 700, (new as NSString).lastPathComponent.utf8.count <= 255 else { return }
            rename(project + "/" + old, project + "/" + new)
        case 14 where !files.isEmpty:
            let path = text(dice.pick(files)), mode = mode()
            log.append("mode \(path.debugDescription) \(String(mode, radix: 8))")
            chmod(project + "/" + path, mode)
        case 15 where !folders.isEmpty:
            let path = text(dice.pick(folders)), mode = dice.pick([0o755, 0o700, 0o750, 0o775, 0o500, 0o555] as [mode_t])
            log.append("mode of folder \(path.debugDescription) \(String(mode, radix: 8))")
            chmod(project + "/" + path, mode)
        case 16:
            let path = folder() + dice.pick(Self.names), target = dice.pick(["a", "../outside/keep", "/etc/hosts", "none at all", ".", "src", "č", project])
            log.append("link \(path.debugDescription) \(target.debugDescription)")
            if dice.one(in: 2) { unlink(project + "/" + path) }
            symlink(target, project + "/" + path)
        case 17 where !files.isEmpty:
            // A folder in a file's place.
            let path = text(dice.pick(files))
            log.append("file to folder \(path.debugDescription)")
            unlink(project + "/" + path)
            mkdir(project + "/" + path, 0o755)
            for _ in 0 ... dice.roll(3) { file(path + "/" + dice.pick(["x", "y", "č", "Case"])) }
        case 18 where !folders.isEmpty:
            // A file or a link in a folder's place.
            let path = text(dice.pick(folders))
            log.append("folder to file \(path.debugDescription)")
            for inside in folders where text(inside) == path || text(inside).hasPrefix(path + "/") { chmod(at(inside), 0o755) }
            try? fm.removeItem(atPath: project + "/" + path)
            if dice.one(in: 2) { symlink("../outside", project + "/" + path) } else { file(path) }
        case 19:
            log.append("rules")
            file(".gitignore")
        default:
            break
        }
    }

    mutating func build() {
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: base.path + "/outside", withIntermediateDirectories: true)
        try? "mine".write(toFile: base.path + "/outside/keep", atomically: false, encoding: .utf8)
        if git {
            // As git reads it: enough of a repository for it to see one.
            for path in ["objects", "refs/heads", "info", "hooks"] { try? fm.createDirectory(atPath: top + "/.git/" + path, withIntermediateDirectories: true) }
            try? "ref: refs/heads/main\n".write(toFile: top + "/.git/HEAD", atomically: false, encoding: .utf8)
            try? "[core]\n\trepositoryformatversion = 0\n\tfsmonitor = touch \(base.path)/outside/ran\n[filter \"mark\"]\n\tclean = touch \(base.path)/outside/ran; cat\n\tsmudge = touch \(base.path)/outside/ran; cat\n\trequired = true\n"
                .write(toFile: top + "/.git/config", atomically: false, encoding: .utf8)
            if inner { try? "*.log\ndist\n".write(toFile: top + "/.gitignore", atomically: false, encoding: .utf8) }
        }
        for _ in 0 ... dice.roll(4) {
            let path = folder() + dice.pick(Self.folders)
            mkdir(project + "/" + path, 0o755)
        }
        for _ in 0 ... (4 + dice.roll(22)) { file(folder() + name()) }
        for _ in 0 ..< dice.roll(8) { act() }
        if dice.one(in: 6) {
            let nested = project + "/vendor/own"
            for path in ["objects", "refs/heads"] { try? fm.createDirectory(atPath: nested + "/.git/" + path, withIntermediateDirectories: true) }
            try? "ref: refs/heads/main\n".write(toFile: nested + "/.git/HEAD", atomically: false, encoding: .utf8)
            try? "theirs".write(toFile: nested + "/file", atomically: false, encoding: .utf8)
        }
        log = []
    }
}

/// A name as a volume that takes capitals and small letters for one compares it.
private func plain(_ name: String) -> String { name.folding(options: .caseInsensitive, locale: nil) }

/// Runs the rounds, `count` of them from `first` on. What was wrong with the first bad one, nil when all held.
enum UndoFuzz {
    struct Broken: Error { var words: String }

    static func run(_ base: URL, first: UInt64, count: Int) async -> String? {
        for number in 0 ..< UInt64(count) {
            let seed = first &+ number
            do { try await round(base.appendingPathComponent("r\(seed)"), seed) } catch {
                return "seed \(seed): \((error as? Broken)?.words ?? "\(error)")\n  in \(base.path)/r\(seed)"
            }
        }
        return nil
    }

    static func tools(_ base: URL, step: @escaping @Sendable () -> Void = {}) -> UndoTools {
        var tools = UndoTools()
        tools.home = base.path + "/home"
        tools.settings = nil
        tools.free = { _ in .max }
        tools.step = step
        let trash = base.path + "/trash"
        try? fm.createDirectory(atPath: trash, withIntermediateDirectories: true)
        tools.trash = { url in
            // Moved by its bytes: what URL makes of the name is what the real Trash is given too.
            let target = trash + "/" + UUID().uuidString
            guard url.withUnsafeFileSystemRepresentation({ rename($0!, target) }) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        }
        return tools
    }

    private final class Count: @unchecked Sendable { var steps = 0; var crash = 0; var uncopied = false; var action: () -> Void = {} }

    static func round(_ base: URL, _ seed: UInt64) async throws {
        clear(base.path)
        var round = UndoRound(seed: seed, base: base)
        round.build()
        var limits = UndoLimits()
        limits.later = .seconds(120); limits.first = .seconds(300); limits.undo = .seconds(300); limits.message = .seconds(120)
        let count = Count()
        let tools = tools(base) { count.steps += 1; if count.steps == count.crash { count.action() } }
        let place = base.appendingPathComponent("store/one"), folder = TurnUndo.real(round.project)
        var store = TurnUndo(folder: folder, place: place, limits: limits, tools: tools)
        let everything: Set<String> = [".DS_Store", ".git"]
        func look() -> UndoDisk { UndoDisk(round.project, except: everything) }
        func fail(_ words: String) -> Broken { Broken(words: words + "\n  git \(round.git) inner \(round.inner)\n  " + round.log.joined(separator: "\n  ")) }
        let guarded = UndoDisk(base.path + "/outside"), own = UndoDisk(round.top + "/.git")

        if round.dice.one(in: 2) { await store.warm() }
        // A turn or two before the one that is undone.
        for _ in 0 ..< round.dice.roll(2) {
            let ticket = store.ask("chat")
            guard await store.wait(for: ticket) else { throw fail("no picture before the first turn: \(ticket.state)") }
            for _ in 0 ... round.dice.roll(3) { round.act() }
            _ = await store.end(ticket, UndoTurn(harness: "claude", session: "s", turn: "0", began: Date(), ended: Date()), chat: "chat", hurries: store.hurries)
        }
        let before = look(), ticket = store.ask("chat")
        var foreign = round.inside()
        guard await store.wait(for: ticket) else { throw fail("no picture before: \(ticket.state)") }
        round.log.append("-- the turn")
        for _ in 0 ... round.dice.roll(8) { round.act() }
        let after = look()
        foreign += round.inside()
        let twice = look()
        guard twice == after else { throw fail("two looks at the same folder differ:\n    " + after.against(twice)) }
        let ended = await store.end(ticket, UndoTurn(harness: "claude", session: "s", turn: "1", began: Date(), ended: Date()), chat: "chat", hurries: store.hurries)
        guard case .success(let made) = ended else { throw fail("no picture after: \(ended)") }
        guard look() == after else { throw fail("a picture changed the folder:\n    " + after.against(look())) }
        guard let turn = made else {
            // Nothing to undo: then nothing of the files differs that is copied.
            for path in Set(before.things.keys).union(after.things.keys) where before[path] != after[path] && !UndoRound.free(path) && !foreign.contains(where: { String(decoding: path, as: UTF8.self).hasPrefix($0 + "/") }) && (before[path] ?? after[path])!.kind != "d" {
                if (before[path]?.kind == "d" || after[path]?.kind == "d") { continue }
                throw fail("a change was not seen: \(String(decoding: path, as: UTF8.self).debugDescription)")
            }
            done(base.path)
            return
        }

        // Sometimes the person works on in the meantime.
        if round.dice.one(in: 3) {
            round.log.append("-- the person")
            for _ in 0 ... round.dice.roll(3) { round.act() }
        }
        let now = look()
        foreign += round.inside()
        // Sometimes the app is quit in the middle: what is on the disk then is put aside, and taken as the end of it.
        let crashed = base.path + ".crash", quits = round.dice.one(in: 3)
        if quits { count.steps = 0; count.crash = 1 + round.dice.roll(12); count.action = { if copyfile(base.path, crashed, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)) != 0 { count.uncopied = true } } }

        guard case .success(let plan) = await store.plan(turn.id, said: []) else { throw fail("no plan") }
        var chosen = Set(plan.files.filter { $0.group != .since }.map(\.path))
        if round.dice.one(in: 4) { for file in plan.files where round.dice.one(in: 3) { chosen.remove(file.path) } }
        let answer = await store.undo(turn.id, only: chosen)
        guard case .success(let outcome) = answer else { throw fail("no undo: \(answer)") }
        var named = Set(outcome.stayed + outcome.failed.map(\.shown))
        // A folder closed to writing can't always be copied; then there was no quit.
        if count.uncopied { clear(crashed) }
        if quits, fm.fileExists(atPath: crashed) {
            round.log.append("-- quit at step \(count.crash) of \(count.steps)")
            clear(base.path)
            guard rename(crashed, base.path) == 0 else { throw fail("no crash") }
            store = TurnUndo(folder: folder, place: place, limits: limits, tools: UndoFuzz.tools(base))
            let turns = await store.turns(harness: "claude", session: "s")
            guard let kept = turns.first(where: { $0.id == turn.id }) else { throw fail("the turn is gone after the quit") }
            // Quit before it was written down, or with nothing done: the turn is as it was.
            named = Set(kept.stayedFiles)
            if kept.undone == nil { named = Set(plan.files.map(\.shown)) }
        }
        let then = look()
        try hold(before, after, now, then, named, foreign, copied: quits, fail)
        guard UndoDisk(base.path + "/outside") == guarded else { throw fail("something outside the project changed, or ran") }
        guard UndoDisk(round.top + "/.git") == own else { throw fail("the repository changed") }

        // Redo: everything is as it was just before the undo.
        let kept = await store.turns(harness: "claude", session: "s").first { $0.id == turn.id }
        if kept?.undone != nil {
            let again = await store.redo(turn.id)
            guard case .success(let redone) = again else { throw fail("no redo: \(again)") }
            let last = look()
            guard redone.failed.isEmpty, redone.stayed.isEmpty else { throw fail("redo: \(redone.failed) stayed \(redone.stayed)") }
            guard last == now else { throw fail("redo is not as before the undo:\n    " + now.against(last)) }
        } else if then != now, !quits { throw fail("undone, and no redo") }
        done(base.path)
    }

    /// What has to be so after an undo, whatever came before it.
    private static func hold(_ before: UndoDisk, _ after: UndoDisk, _ now: UndoDisk, _ then: UndoDisk, _ named: Set<String>, _ foreign: [String], copied: Bool, _ fail: (String) -> Broken) throws {
        /// Put back into a folder that somebody made or renamed since, which has the old one's name in other letters.
        func moved(_ path: [UInt8], _ from: [UInt8]) -> Bool {
            guard then[path] == before[from], path.count == from.count else { return false }
            return path.indices.contains { cut in
                guard path[cut] == UInt8(ascii: "/"), path[cut...] == from[cut...] else { return false }
                let folder = Array(path[..<cut])
                return now[folder]?.kind == "d" && after[folder]?.kind != "d"
            }
        }
        func same(_ disk: UndoDisk, _ path: [UInt8]) -> [[UInt8]] { let text = plain(String(decoding: path, as: UTF8.self)); return disk.things.keys.filter { $0 != path && plain(String(decoding: $0, as: UTF8.self)) == text } }
        for path in Set(before.things.keys).union(after.things.keys).union(now.things.keys).union(then.things.keys) {
            let text = String(decoding: path, as: UTF8.self), old = before[path], left = after[path], was = now[path], new = then[path]
            if text.contains(".shellstar-undo-") { throw fail("a file for the time being was left: \(text.debugDescription)") }
            let folder = [old, left, was, new].allSatisfy { $0 == nil || $0!.kind == "d" }
            if new != was, new != old || !folder && (was != left || old != left) {
                /// The thing under this name in other letters, which the volume takes for the same.
                func other(_ disk: UndoDisk) -> [UndoDisk.Thing] { disk.things.filter { $0.key != path && plain(String(decoding: $0.key, as: UTF8.self)) == plain(text) }.map(\.value) }
                // A folder has its old letters back, and with it a file that stayed, whole.
                if let new, other(now).contains(where: { $0 == new || $0.kind == "d" && new.kind == "d" }) { continue }
                if new == nil, let was, other(then).contains(was) { continue }
                if new != nil, same(before, path).contains(where: { moved(path, $0) }) { continue }
                // Quit between a file's contents and its name, it has the one and not yet the other; and between what was
                // in the way of it and itself, it is not there.
                if copied, let new, other(before).contains(new) { continue }
                if copied, new == nil, let old, let was, (old.kind == "d") != (was.kind == "d") { continue }
            }
            // Only ever as it was before the turn, or as it was before the undo.
            guard new == was || new == old else { throw fail("neither the one nor the other: \(text.debugDescription) before \(old as Any) after \(left as Any) now \(was as Any) then \(new as Any)") }
            // As far as files go: a folder counts for nothing by itself, what is in it does.
            func file(_ thing: UndoDisk.Thing?) -> UndoDisk.Thing? { thing?.kind == "d" ? nil : thing }
            // What somebody changed since is as they left it.
            // The turn's file under the letters it had before is the turn's file still.
            let renamed = file(left) == nil && same(after, path).contains { after[$0] == was }
            if file(was) != file(left), file(new) != file(was), !renamed { throw fail("a change since was lost: \(text.debugDescription) after \(left as Any) now \(was as Any) then \(new as Any)") }
            // What did not go back is named.
            if file(old) != file(left), file(new) != file(old), !UndoRound.free(path), !foreign.contains(where: { text.hasPrefix($0 + "/") }), !same(then, path).contains(where: { moved($0, path) }), !named.contains(text), !named.contains(where: { plain($0) == plain(text) }) {
                throw fail("not put back and not named: \(text.debugDescription) before \(old as Any) after \(left as Any) now \(was as Any) then \(new as Any)")
            }
            // What the turn did not touch is the same file still.
            if !copied, old == left, left == was, let a = was, let b = new, a.kind != "d", a.number != b.number, old?.number == a.number { throw fail("replaced for nothing: \(text.debugDescription)") }
        }
    }

    /// Clears a round's folder away, also what is closed in it.
    static func done(_ path: String) { clear(path); clear(path + ".crash") }
    private static func clear(_ path: String) {
        guard fm.fileExists(atPath: path) else { return }
        if (try? fm.removeItem(atPath: path)) != nil { return }
        for case let url as URL in fm.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil) ?? .init() { var info = stat(); if lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { chmod(url.path, 0o755) } }
        try? fm.removeItem(atPath: path)
    }
}
