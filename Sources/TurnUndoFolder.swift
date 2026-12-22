import CryptoKit
import Darwin
import Foundation

// What Undo a Turn needs of the disk and of git, below the store and its rules (TurnUndo.swift): paths by their bytes,
// a folder that is read and written without ever following a link out of it, and git started without a shell, with a
// limit on its time.

/// A path below a project's folder, by its bytes as the disk has them. A String will not do: it takes "č" in one letter
/// and "č" in two for the same, and does not see a "/" that a combining mark follows.
struct UndoPath: Hashable, Comparable, Sendable, Codable {
    let bytes: [UInt8]

    init(_ bytes: some Sequence<UInt8>) { self.bytes = Array(bytes) }
    init(_ text: String) { bytes = Array(text.utf8) }

    /// For the person to read. What is not text shows as a mark.
    var text: String { String(decoding: bytes, as: UTF8.self) }
    var parts: [ArraySlice<UInt8>] { bytes.split(separator: 0x2F, omittingEmptySubsequences: false) }
    var name: [UInt8] { bytes.lastIndex(of: 0x2F).map { Array(bytes[($0 + 1)...]) } ?? bytes }
    var parent: UndoPath? { bytes.lastIndex(of: 0x2F).map { UndoPath(bytes[..<$0]) } }
    /// Every folder on the way to it, the outermost first.
    var folders: [UndoPath] { bytes.indices.filter { bytes[$0] == 0x2F }.map { UndoPath(bytes[..<$0]) } }

    func adding(_ name: some Sequence<UInt8>) -> UndoPath { UndoPath(bytes + [0x2F] + name) }
    func below(_ folder: UndoPath) -> Bool {
        bytes.count > folder.bytes.count + 1 && bytes[folder.bytes.count] == 0x2F && bytes.starts(with: folder.bytes)
    }

    /// Whether it names something below the folder, and nothing of git's own there: no step up, no empty step, no `.git`
    /// in any letter case, also with the invisible letters that HFS+ leaves out of a name.
    var sound: Bool {
        guard !bytes.isEmpty, !bytes.contains(0) else { return false }
        return parts.allSatisfy { !$0.isEmpty && !$0.elementsEqual([0x2E]) && !$0.elementsEqual([0x2E, 0x2E]) && !Self.git($0) }
    }
    static func git(_ name: some Collection<UInt8>) -> Bool {
        // The invisible letters take three bytes each, sixteen at the most in a name that could pass for it.
        guard name.count >= 4, name.count <= 64, name.first == 0x2E || name.first == 0xE2 || name.first == 0xEF else { return false }
        let plain = String(decoding: name, as: UTF8.self).unicodeScalars.filter {
            !(0x200C ... 0x200F).contains($0.value) && !(0x202A ... 0x202E).contains($0.value) && !(0x206A ... 0x206F).contains($0.value) && $0.value != 0xFEFF
        }
        return String(String.UnicodeScalarView(plain)).lowercased() == ".git"
    }

    /// The path as a volume that does not tell capitals from small letters compares it.
    var folded: UndoPath {
        // Most names are plain ASCII, for which this is all there is to it.
        if bytes.allSatisfy({ $0 < 0x80 }) { return UndoPath(bytes.map { (0x41 ... 0x5A).contains($0) ? $0 + 0x20 : $0 }) }
        // Not small letters: to the volume "ß" is "SS" too, and "ς" is "σ". The nine old Cyrillic letters it knows as well.
        let folded = text.decomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil).decomposedStringWithCanonicalMapping
        guard folded.unicodeScalars.contains(where: { Self.cyrillic[$0] != nil }) else { return UndoPath(folded) }
        var plain = String.UnicodeScalarView()
        for letter in folded.unicodeScalars { plain.append(Self.cyrillic[letter] ?? letter) }
        return UndoPath(String(plain))
    }
    private static let cyrillic: [Unicode.Scalar: Unicode.Scalar] = ["\u{1C80}": "в", "\u{1C81}": "д", "\u{1C82}": "о", "\u{1C83}": "с", "\u{1C84}": "т", "\u{1C85}": "т",
                                                                      "\u{1C86}": "ъ", "\u{1C87}": "ѣ", "\u{1C88}": "ꙋ"]

    static func < (a: UndoPath, b: UndoPath) -> Bool { a.bytes.lexicographicallyPrecedes(b.bytes) }

    // As text where it is text; else its bytes after a letter that no path has.
    init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        if text.utf8.first == 0, let data = Data(base64Encoded: String(text.dropFirst())) { bytes = Array(data) } else { bytes = Array(text.utf8) }
    }
    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(String(validating: bytes, as: UTF8.self) ?? "\u{0}" + Data(bytes).base64EncodedString())
    }
}

/// What a file is and holds, as git and the disk say it together: a file, a program or a link; the digest of its
/// contents by which git keeps them; and all of its permission bits, of which git keeps only one.
struct UndoState: Equatable, Sendable {
    enum Kind: UInt8, Sendable { case file, program, link }
    var kind: Kind
    var blob: UndoBlob
    /// 0 for a link, which has none of its own.
    var perms: UInt16

    /// The permission bits a file has when nothing else is noted of it.
    static func usual(_ kind: Kind) -> UInt16 { kind == .link ? 0 : kind == .program ? 0o755 : 0o644 }
    static let usualFolder: UInt16 = 0o755
}

/// The digest git keeps contents under.
struct UndoBlob: Hashable, Sendable {
    let a, b: UInt64
    let c: UInt32

    init?(_ hex: some Collection<UInt8>) {
        guard hex.count == 40 else { return nil }
        var values: (UInt64, UInt64, UInt64) = (0, 0, 0), place = 0
        for digit in hex {
            let value: UInt64
            switch digit {
            case 0x30 ... 0x39: value = UInt64(digit - 0x30)
            case 0x61 ... 0x66: value = UInt64(digit - 0x57)
            default: return nil
            }
            if place < 16 { values.0 = values.0 << 4 | value } else if place < 32 { values.1 = values.1 << 4 | value } else { values.2 = values.2 << 4 | value }
            place += 1
        }
        (a, b, c) = (values.0, values.1, UInt32(values.2))
    }
    /// The digest of these contents, worked out here.
    init(of data: some DataProtocol) {
        var digest = Insecure.SHA1()
        digest.update(data: Data("blob \(data.count)\u{0}".utf8))
        digest.update(data: data)
        let bytes = Array(digest.finalize())
        a = bytes[0 ..< 8].reduce(0) { $0 << 8 | UInt64($1) }
        b = bytes[8 ..< 16].reduce(0) { $0 << 8 | UInt64($1) }
        c = bytes[16 ..< 20].reduce(0) { $0 << 8 | UInt32($1) }
    }
    var hex: String { String(format: "%016llx%016llx%08x", a, b, c) }
}

/// Why a file could not be put back, in words that follow its name and a colon.
struct UndoFault: LocalizedError, Equatable, Sendable {
    let words: String
    init(_ words: String) { self.words = words }
    init(errno code: Int32) {
        words = switch code {
        case ENOSPC, EDQUOT: "the disk is full"
        case EACCES: "you have no permission to change it"
        case EPERM: "it is locked"
        case EROFS: "the disk can only be read"
        case ENOTDIR, EEXIST, EISDIR, ENOTEMPTY, ELOOP: "something else is in its place"
        case ENAMETOOLONG: "its name is too long for this disk"
        default: String(cString: strerror(code)).lowercased()
        }
    }
    var errorDescription: String? { words }
    /// It is not as the turn left it any more: found out only as it was about to be changed.
    static let changed = UndoFault("it has changed since")
}

/// A folder below which files are looked at and changed, and never outside it: each folder on the way to a file is
/// opened from the one before it, a link in its place refused. So nothing that swaps a folder for a link meanwhile can
/// lead a write out.
final class UndoFolder: Sendable {
    let path: String
    private let top: Int32

    /// One entry of a folder, as the disk lists it.
    struct Entry {
        enum Kind { case file, folder, link, other }
        var name: [UInt8]
        var kind: Kind
        var perms: UInt16
        var size: Int64
        /// When its contents last changed, in nanoseconds.
        var changed: Int64
        /// When anything about it last changed, its place and its name too. The system alone writes this one.
        var touched: Int64 = 0
        var number: UInt64
        /// Its contents are not on this Mac: iCloud would fetch them on a read.
        var away = false
    }

    init(_ path: String) throws {
        self.path = path
        top = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard top >= 0 else { throw UndoFault(errno: errno) }
    }
    deinit { close(top) }

    /// Whether the volume tells capitals from small letters.
    var tellsCase: Bool { fpathconf(top, _PC_CASE_SENSITIVE) == 1 }

    /// The folder at `path`, opened, for the caller to close. Nil is the folder itself.
    func enter(_ path: UndoPath?) throws -> Int32 {
        var at = openat(top, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard at >= 0 else { throw UndoFault(errno: errno) }
        guard let path else { return at }
        guard path.sound else { close(at); throw UndoFault("its name can’t be used here") }
        for part in path.parts {
            let next = Self.text(part) { openat(at, $0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW) }
            let code = errno
            close(at)
            guard next >= 0 else { throw UndoFault(errno: code) }
            at = next
        }
        return at
    }
    /// Does something with the folder that a file is in and the file's name in it.
    func at<Value>(_ path: UndoPath, _ body: (_ folder: Int32, _ name: [CChar]) throws -> Value) throws -> Value {
        guard path.sound else { throw UndoFault("its name can’t be used here") }
        let folder = try enter(path.parent)
        defer { close(folder) }
        return try body(folder, path.name.map { CChar(bitPattern: $0) } + [0])
    }
    static func text<Value>(_ bytes: some Sequence<UInt8>, _ body: (UnsafePointer<CChar>) -> Value) -> Value {
        (bytes.map { CChar(bitPattern: $0) } + [0]).withUnsafeBufferPointer { body($0.baseAddress!) }
    }

    /// What is at the path, a link itself and not what it points at. Nil when nothing is, or something other than a
    /// folder is on the way.
    func look(_ path: UndoPath) -> stat? {
        try? at(path) { folder, name in
            var info = stat()
            guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw UndoFault(errno: errno) }
            return info
        }
    }
    static func kind(_ info: stat) -> Entry.Kind {
        switch info.st_mode & S_IFMT {
        case S_IFREG: .file
        case S_IFDIR: .folder
        case S_IFLNK: .link
        default: .other
        }
    }

    /// What a folder holds, read in one go: names, kinds, permissions, sizes, times.
    static func list(_ folder: Int32) throws -> [Entry] {
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
            | attrgroup_t(bitPattern: ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME | ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS | ATTR_CMN_FILEID)
        wanted.fileattr = attrgroup_t(bitPattern: ATTR_FILE_DATALENGTH)
        let size = 1 << 17, buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }
        // Listed from its start, whatever was read of it before.
        guard lseek(folder, 0, SEEK_SET) >= 0 else { throw UndoFault(errno: errno) }
        var entries: [Entry] = []
        while true {
            let count = getattrlistbulk(folder, &wanted, buffer, size, 0)
            if count == 0 { return entries }
            guard count > 0 else {
                if errno == EINTR { continue }
                throw UndoFault(errno: errno)
            }
            var start = UnsafeRawPointer(buffer)
            for _ in 0 ..< count {
                let length = start.loadUnaligned(as: UInt32.self)
                var at = start + 4
                let common = at.loadUnaligned(as: UInt32.self), file = (at + 12).loadUnaligned(as: UInt32.self)
                at += 20
                var fault: UInt32 = 0
                if common & UInt32(bitPattern: ATTR_CMN_ERROR) != 0 { fault = at.loadUnaligned(as: UInt32.self); at += 4 }
                guard common & UInt32(bitPattern: ATTR_CMN_NAME) != 0 else { throw UndoFault(errno: EIO) }
                let place = at + Int(at.loadUnaligned(as: Int32.self)), letters = (at + 4).loadUnaligned(as: UInt32.self)
                at += 8
                var entry = Entry(name: Array(UnsafeRawBufferPointer(start: place, count: max(0, Int(letters) - 1))), kind: .other, perms: 0, size: 0, changed: 0, number: 0)
                if common & UInt32(bitPattern: ATTR_CMN_OBJTYPE) != 0 {
                    switch at.loadUnaligned(as: UInt32.self) {
                    case 1: entry.kind = .file
                    case 2: entry.kind = .folder
                    case 5: entry.kind = .link
                    default: break
                    }
                    at += 4
                }
                if common & UInt32(bitPattern: ATTR_CMN_MODTIME) != 0 {
                    entry.changed = at.loadUnaligned(as: Int64.self) &* 1_000_000_000 &+ (at + 8).loadUnaligned(as: Int64.self)
                    at += 16
                }
                if common & UInt32(bitPattern: ATTR_CMN_CHGTIME) != 0 {
                    entry.touched = at.loadUnaligned(as: Int64.self) &* 1_000_000_000 &+ (at + 8).loadUnaligned(as: Int64.self)
                    at += 16
                }
                if common & UInt32(bitPattern: ATTR_CMN_ACCESSMASK) != 0 { entry.perms = UInt16(truncatingIfNeeded: at.loadUnaligned(as: UInt32.self) & 0o7777); at += 4 }
                if common & UInt32(bitPattern: ATTR_CMN_FLAGS) != 0 { entry.away = at.loadUnaligned(as: UInt32.self) & UInt32(SF_DATALESS) != 0; at += 4 }
                if common & UInt32(bitPattern: ATTR_CMN_FILEID) != 0 { entry.number = at.loadUnaligned(as: UInt64.self); at += 8 }
                if file & UInt32(bitPattern: ATTR_FILE_DATALENGTH) != 0 { entry.size = at.loadUnaligned(as: Int64.self) }
                // What could not be asked about is nothing that is known: neither a file nor a folder.
                if fault != 0 { entry.kind = .other }
                entries.append(entry)
                start += Int(length)
            }
        }
    }
    func list(_ path: UndoPath?) throws -> [Entry] {
        let folder = try enter(path)
        defer { close(folder) }
        return try Self.list(folder)
    }

    // MARK: Reading a file

    /// What is at the path now, its contents read. Nil when nothing is there. Something that is no file and no link
    /// throws, and so does a file that can't be read.
    func state(_ path: UndoPath) throws -> UndoState? {
        guard look(path) != nil else { return nil }
        return try at(path) { try Self.state($0, $1) }
    }
    private static func state(_ folder: Int32, _ name: [CChar]) throws -> UndoState {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw UndoFault(errno: errno) }
        switch kind(info) {
        case .link:
            return UndoState(kind: .link, blob: UndoBlob(of: Data(try target(folder, name))), perms: 0)
        case .file:
            let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { throw UndoFault(errno: errno) }
            defer { close(file) }
            let perms = UInt16(info.st_mode & 0o7777)
            return UndoState(kind: perms & 0o100 == 0 ? .file : .program, blob: UndoBlob(of: try read(file)), perms: perms)
        case .folder, .other:
            throw UndoFault("something else is in its place")
        }
    }
    private static func target(_ folder: Int32, _ name: [CChar]) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) + 1)
        let count = buffer.withUnsafeMutableBytes { readlinkat(folder, name, $0.baseAddress!.assumingMemoryBound(to: CChar.self), $0.count) }
        guard count >= 0 else { throw UndoFault(errno: errno) }
        return Array(buffer[..<count])
    }
    private static func read(_ file: Int32) throws -> Data {
        var info = stat()
        guard fstat(file, &info) == 0 else { throw UndoFault(errno: errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw UndoFault("something else is in its place") }
        var data = Data()
        data.reserveCapacity(Int(min(info.st_size, 1 << 26)))
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = Darwin.read(file, &buffer, buffer.count)
            if count == 0 { return data }
            guard count > 0 else {
                if errno == EINTR { continue }
                throw UndoFault(errno: errno)
            }
            data.append(contentsOf: buffer[..<count])
        }
    }

    // MARK: Changing files

    /// What a file for the time being is called: beside the one it is for, so that it only has to be renamed.
    static func temporary(_ mark: String) -> String { ".shellstar-undo-" + mark + "-" }

    /// Puts `state`, with these contents, in place of what is there, which is `now`. The two change places in one step,
    /// and only then is the old one looked at again: what somebody saved in that very moment is put back, and the file
    /// stays as they left it.
    func replace(_ path: UndoPath, now: UndoState, with state: UndoState, contents: Data, mark: String, step: () -> Void) throws {
        try at(path) { folder, name in
            guard try Self.state(folder, name) == now else { throw UndoFault.changed }
            var before = stat()
            guard fstatat(folder, name, &before, AT_SYMLINK_NOFOLLOW) == 0 else { throw UndoFault(errno: errno) }
            guard before.st_uid == geteuid() else { throw UndoFault("it belongs to another user") }
            let spare = try Self.make(folder, state, contents, like: now.kind == .link || state.kind == .link ? nil : name, mark: mark)
            var left = true
            defer { if left { unlinkat(folder, spare, 0) } }
            step()
            if renameatx_np(folder, spare, folder, name, UInt32(RENAME_SWAP)) != 0 {
                guard errno == ENOTSUP || errno == EINVAL else { throw UndoFault(errno: errno) }
                // A volume that can't swap two files: the look and the rename are two steps, with nothing between them.
                guard try Self.state(folder, name) == now else { throw UndoFault.changed }
                guard renameat(folder, spare, folder, name) == 0 else { throw UndoFault(errno: errno) }
                left = false
                return
            }
            step()
            var after = stat()
            let same = fstatat(folder, spare, &after, AT_SYMLINK_NOFOLLOW) == 0 && after.st_ino == before.st_ino && after.st_size == before.st_size
                && after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec && after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec
                && after.st_mode == before.st_mode
            if !same, (try? Self.state(folder, spare)) != now {
                // Back as it was. Were this to fail too, what the person saved stays under the spare name.
                left = renameatx_np(folder, spare, folder, name, UInt32(RENAME_SWAP)) == 0
                throw UndoFault.changed
            }
        }
    }

    /// Makes a file or a link that is not there. What appears in its place meanwhile is left alone.
    func create(_ path: UndoPath, _ state: UndoState, contents: Data, mark: String, safely: Bool = true, step: () -> Void) throws {
        try at(path) { folder, name in
            var info = stat()
            guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) != 0 else { throw UndoFault(errno: EEXIST) }
            let spare = try Self.make(folder, state, contents, like: nil, mark: mark, safely: safely)
            var left = true
            defer { if left { unlinkat(folder, spare, 0) } }
            step()
            if renameatx_np(folder, spare, folder, name, UInt32(RENAME_EXCL)) != 0 {
                guard errno == ENOTSUP || errno == EINVAL else { throw UndoFault(errno: errno) }
                guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) != 0 else { throw UndoFault(errno: EEXIST) }
                guard renameat(folder, spare, folder, name) == 0 else { throw UndoFault(errno: errno) }
            }
            left = false
        }
    }

    /// Writes the contents whole under a spare name, with their permissions, and with the tags, the access list and the
    /// date of the file they are to take the place of.
    private static func make(_ folder: Int32, _ state: UndoState, _ contents: Data, like: [CChar]?, mark: String, safely: Bool = true) throws -> [CChar] {
        let spare = Array((temporary(mark) + UUID().uuidString.prefix(8)).utf8CString)
        if state.kind == .link {
            guard !contents.contains(0), text(contents, { symlinkat($0, folder, spare) }) == 0 else { throw UndoFault(errno: errno) }
            return spare
        }
        let file = openat(folder, spare, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw UndoFault(errno: errno) }
        defer { close(file) }
        do {
            try contents.withUnsafeBytes { bytes in
                var written = 0
                while written < bytes.count {
                    let count = write(file, bytes.baseAddress! + written, bytes.count - written)
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { throw UndoFault(errno: count < 0 ? errno : EIO) }
                    written += count
                }
            }
            if let like {
                let old = openat(folder, like, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                if old >= 0 {
                    defer { close(old) }
                    // What can't be taken over, on a volume without it, is no reason to leave the file as it is.
                    _ = fcopyfile(old, file, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_ACL))
                    var info = stat()
                    if fstat(old, &info) == 0 {
                        var date = attrlist(), born = info.st_birthtimespec
                        date.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
                        date.commonattr = attrgroup_t(bitPattern: ATTR_CMN_CRTIME)
                        _ = fsetattrlist(file, &date, &born, MemoryLayout<timespec>.size, 0)
                    }
                }
            }
            guard fchmod(file, mode_t(state.perms)) == 0, !safely || fsync(file) == 0 else { throw UndoFault(errno: errno) }
        } catch {
            unlinkat(folder, spare, 0)
            throw error
        }
        return spare
    }

    /// Changes only the permission bits, of a file or a folder that has `now`.
    func permit(_ path: UndoPath, now: UInt16, _ perms: UInt16) throws {
        try at(path) { folder, name in
            var info = stat()
            guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw UndoFault(errno: errno) }
            guard info.st_mode & S_IFMT != S_IFLNK, UInt16(info.st_mode & 0o7777) == now else { throw UndoFault.changed }
            guard fchmodat(folder, name, mode_t(perms), AT_SYMLINK_NOFOLLOW) == 0 else { throw UndoFault(errno: errno) }
        }
    }

    /// Gives a file or a folder the name it had, where the volume takes the two names for one: each step of the path
    /// that is written in other letters is renamed.
    func rename(_ path: UndoPath, step: () -> Void) throws {
        var walked: UndoPath?
        for part in path.parts {
            let folder = try enter(walked)
            defer { close(folder) }
            let wanted = Array(part)
            var info = stat()
            guard Self.text(wanted, { fstatat(folder, $0, &info, AT_SYMLINK_NOFOLLOW) }) == 0 else { throw UndoFault(errno: errno) }
            let listed = try Self.list(folder)
            if !listed.contains(where: { $0.name == wanted }), let there = listed.first(where: { $0.number == info.st_ino }) {
                step()
                guard Self.text(there.name, { old in Self.text(wanted) { renameat(folder, old, folder, $0) } }) == 0 else { throw UndoFault(errno: errno) }
            }
            walked = walked?.adding(wanted) ?? UndoPath(wanted)
        }
    }

    /// Takes a file, a link or a whole folder away, to the Trash. `check` has the last look, just before it.
    func discard(_ path: UndoPath, to trash: (URL) throws -> Void, check: () throws -> Void, step: () -> Void) throws {
        try at(path) { folder, name in
            // Where the folder really is, as the kernel says: no link is on this path.
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) + 1)
            guard fcntl(folder, F_GETPATH, &buffer) == 0 else { throw UndoFault(errno: errno) }
            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) } + [0x2F] + path.name
            let url = Self.text(bytes) { URL(fileURLWithFileSystemRepresentation: $0, isDirectory: false, relativeTo: nil) }
            step()
            try check()
            step()
            do { try trash(url) } catch let fault as UndoFault { throw fault } catch {
                let code = (error as NSError).code
                throw UndoFault(code == NSFeatureUnsupportedError ? "this disk has no Trash" : code == NSFileWriteNoPermissionError ? "it is locked" : "it could not go to the Trash")
            }
            var info = stat()
            guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) != 0 else { throw UndoFault("it could not go to the Trash") }
        }
    }

    /// Makes the folders on the way to `path`, each with the permissions `perms` gives it. The ones that had to be made.
    func makeFolders(to path: UndoPath, perms: (UndoPath) -> UInt16) throws -> [UndoPath] {
        var made: [UndoPath] = []
        for folder in path.folders where try makeFolder(folder, perms: perms(folder)) { made.append(folder) }
        return made
    }
    /// Makes one folder. False when it is there. Written to before its permissions are the last ones, so the person can
    /// always write to it at first (see `TurnUndo`).
    func makeFolder(_ path: UndoPath, perms: UInt16) throws -> Bool {
        try at(path) { folder, name in
            if mkdirat(folder, name, mode_t(perms | 0o700)) != 0 {
                guard errno == EEXIST else { throw UndoFault(errno: errno) }
                var info = stat()
                guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw UndoFault(errno: ENOTDIR) }
                return false
            }
            // Whatever the app's own mask left out.
            fchmodat(folder, name, mode_t(perms | 0o700), AT_SYMLINK_NOFOLLOW)
            return true
        }
    }
    /// Removes a folder that holds nothing, or nothing but Finder's own notes on how to show it. False when it stays.
    @discardableResult func removeFolder(_ path: UndoPath) -> Bool {
        guard let listed = try? list(path), listed.allSatisfy({ $0.name == Self.finder && $0.kind == .file }) else { return false }
        return (try? at(path) { folder, name in
            if !listed.isEmpty {
                let inside = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if inside >= 0 { Self.text(Self.finder) { _ = unlinkat(inside, $0, 0) }; close(inside) }
            }
            return unlinkat(folder, name, AT_REMOVEDIR) == 0
        }) ?? false
    }
    static let finder = Array(".DS_Store".utf8)

    /// The files for the time being that an undo which was cut short left in a folder, by its mark.
    func leftovers(in path: UndoPath?, mark: String) -> [UndoPath] {
        let start = Array(Self.temporary(mark).utf8)
        return ((try? list(path)) ?? []).filter { $0.name.starts(with: start) && $0.kind != .folder }.map { path?.adding($0.name) ?? UndoPath($0.name) }
    }
    func remove(_ path: UndoPath) { _ = try? at(path) { folder, name in unlinkat(folder, name, 0) } }
}

/// git, or any other program, run to its end with what it is given and a limit on its time.
enum UndoProcess {
    struct Answer {
        enum End { case exited, late, stopped }
        var status: Int32 = -1
        var end = End.exited
        var output: [UInt8] = []
        var errors = ""
        var done: Bool { end == .exited && status == 0 }
    }

    /// Runs it and waits, on the calling thread. It has no terminal and nothing the app has open, `input` as its input,
    /// and is ended at the deadline or once `stop` says so. `quiet` gives way to everything else on the Mac. It keeps the
    /// file `holding` open, a lock that is let go only once it has ended too, also when the app has not waited for it.
    static func run(_ program: String, _ arguments: [String], environment: [String: String], directory: String, input: [UInt8] = [],
                    deadline: ContinuousClock.Instant, quiet: Bool = false, holding: Int32 = -1, stop: () -> Bool = { false }) -> Answer {
        var answer = Answer()
        var pipes: [(read: Int32, write: Int32)] = []
        func shut() { for pipe in pipes { if pipe.read >= 0 { close(pipe.read) }; if pipe.write >= 0 { close(pipe.write) } } }
        for _ in 0 ..< 3 {
            var ends: [Int32] = [0, 0]
            guard pipe(&ends) == 0 else { shut(); return answer }
            ends.forEach { _ = fcntl($0, F_SETFD, FD_CLOEXEC) }
            pipes.append((ends[0], ends[1]))
        }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        if quiet { posix_spawnattr_set_qos_class_np(&attributes, QOS_CLASS_UTILITY) }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, pipes[0].read, 0)
        posix_spawn_file_actions_adddup2(&actions, pipes[1].write, 1)
        posix_spawn_file_actions_adddup2(&actions, pipes[2].write, 2)
        posix_spawn_file_actions_addchdir(&actions, directory)
        if holding >= 0 { posix_spawn_file_actions_addinherit_np(&actions, holding) }
        let words = ([program] + arguments).map { strdup($0) } + [nil]
        let values = environment.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { (words + values).forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, program, &actions, &attributes, words, values) == 0 else { shut(); return answer }
        close(pipes[0].read); close(pipes[1].write); close(pipes[2].write)
        pipes[0].read = -1; pipes[1].write = -1; pipes[2].write = -1

        // A program that ends without reading must not end the app with it.
        _ = fcntl(pipes[0].write, F_SETNOSIGPIPE, 1)
        for end in [pipes[0].write, pipes[1].read, pipes[2].read] { _ = fcntl(end, F_SETFL, O_NONBLOCK) }
        if input.isEmpty { close(pipes[0].write); pipes[0].write = -1 }
        var sent = 0, errors: [UInt8] = [], gone = false, status: Int32 = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        /// Reads what is there. False once there will be no more.
        func drain(_ end: Int32, into bytes: inout [UInt8], most: Int) -> Bool {
            while true {
                let count = read(end, &buffer, buffer.count)
                if count > 0 { if bytes.count < most { bytes.append(contentsOf: buffer[..<count]) }; continue }
                if count < 0, errno == EINTR { continue }
                return count < 0 && errno == EAGAIN
            }
        }
        while !gone {
            var ends = [pollfd(fd: pipes[1].read, events: Int16(POLLIN), revents: 0), pollfd(fd: pipes[2].read, events: Int16(POLLIN), revents: 0),
                        pollfd(fd: pipes[0].write, events: Int16(POLLOUT), revents: 0)]
            // Once it has said all there is, it has ended or is about to.
            let silent = pipes[1].read < 0 && pipes[2].read < 0
            _ = poll(&ends, nfds_t(ends.count), silent ? 1 : 25)
            if pipes[1].read >= 0, ends[0].revents != 0, !drain(pipes[1].read, into: &answer.output, most: 1 << 29) { close(pipes[1].read); pipes[1].read = -1 }
            if pipes[2].read >= 0, ends[1].revents != 0, !drain(pipes[2].read, into: &errors, most: 1 << 16) { close(pipes[2].read); pipes[2].read = -1 }
            if pipes[0].write >= 0, ends[2].revents != 0 {
                let count = input.withUnsafeBytes { write(pipes[0].write, $0.baseAddress! + sent, min($0.count - sent, 1 << 16)) }
                if count > 0 { sent += count }
                if sent >= input.count || count < 0 && errno != EAGAIN && errno != EINTR { close(pipes[0].write); pipes[0].write = -1 }
            }
            gone = waitpid(pid, &status, WNOHANG) == pid
            if !gone, answer.end == .exited {
                if stop() { answer.end = .stopped } else if ContinuousClock.now >= deadline { answer.end = .late }
                if answer.end != .exited {
                    // Asked first: git takes its lock files away as it goes.
                    kill(-pid, SIGTERM)
                    for _ in 0 ..< 100 where !gone { usleep(5_000); gone = waitpid(pid, &status, WNOHANG) == pid }
                    if !gone { kill(-pid, SIGKILL); waitpid(pid, &status, 0); gone = true }
                }
            }
        }
        // What it wrote last.
        if pipes[1].read >= 0 { _ = drain(pipes[1].read, into: &answer.output, most: 1 << 29) }
        if pipes[2].read >= 0 { _ = drain(pipes[2].read, into: &errors, most: 1 << 16) }
        shut()
        answer.status = status & 0x7F == 0 ? (status >> 8) & 0xFF : 128 + (status & 0x7F)
        answer.errors = String(decoding: errors, as: UTF8.self)
        return answer
    }
}
