import Foundation
import Synchronization

// What Shellstar looks at outside a chat's project. After a command, it asks macOS whether the files and folders named in it or in the
// script it runs, and the folder it runs in, have changed; it looks nowhere else and keeps only their names with the chat.
//
// Every rule of that stands in this file, and the checks have them as one list of commands with what is asked after each
// (OutsideTests, "What is asked").
//  1. Nothing is asked after a command that only reads (`reads`, `gitReads`).
//  2. A place is a path that the command names, and the folder it runs in where that is outside the project.
//  3. A wide place (`OutsideRules.wide`: the home folder, Documents, /tmp, a whole disk, a folder the project lies in) is never asked
//     about as a whole, only about a file that the command names in it.
//  4. A closed place (`OutsideRules.closed`: Library, the system, apps, a folder with a dot name in the home folder) is not asked
//     about at all, nor is anything in it. A file with such a name right in the home folder, as ~/.zshrc or ~/.netrc, is asked about
//     when a command names it.
//  5. A script is read only where the command names it, up to a megabyte, wherever it lies. What only its text leads to is never sure.
//  6. What git, a package manager or a build keeps for itself is left out of what is found (`OutsideRules.leftOut`).
//  7. A disk on the network (`FarDisk`) is not asked about, nor is it touched to find that out.

/// The places outside the project that one command names.
struct OutsidePlaces: Equatable, Sendable {
    enum Way: Sendable {
        /// The command names the file itself, or a folder it lies in.
        case file, folder
        /// Only the script that the command runs does.
        case script
    }
    /// Whole paths, with every link on the way to them followed.
    var named = Set<String>()
    var scripted = Set<String>()
    /// Of the named ones those that the command only takes away: `rm`, and what `mv` moves.
    var taken = Set<String>()
    /// Those that it only changes in place, and that so were there before it: `sed -i`.
    var edited = Set<String>()
    /// Those that it writes itself by its own words, as `>` and `cp` do.
    var written = Set<String>()
    /// Something of it goes on when it is over: `&`.
    var leaves = false
    /// It names more than are asked about.
    var more = false
    /// They were looked up before the command has run.
    fileprivate(set) var early = false

    var isEmpty: Bool { named.isEmpty && scripted.isEmpty }
    var all: [String] { named.union(scripted).sorted() }
    static func has(_ path: String, in places: Set<String>) -> Bool { places.contains(path) || places.contains { Fence.within(path, $0) && Fence.within($0, path) } }
    /// How the command leads to a file. Nil when it doesn't.
    func way(to path: String) -> Way? {
        if Self.has(path, in: named) { return .file }
        if named.contains(where: { Fence.within(path, $0) }) { return .folder }
        return scripted.contains { Fence.within(path, $0) } ? .script : nil
    }
    /// No command needs more, and a long list of names in one is no reason to look at them all. Of its own, and of its script's.
    static let most = 64
}

/// The disks on the network. One whose server has gone answers nobody, and whoever asks it for anything waits, for minutes or without end:
/// the window too, where a row's words are made. So the way of a path that a command names is followed a link at a time, and ends before
/// such a disk.
enum FarDisk {
    #if TESTING
    /// Folders that stand for such disks.
    static let made = Mutex<[String]>([])
    #endif
    /// Where they are, by the list that macOS keeps itself: no disk is asked for it.
    static func mounts() -> [String] {
        var far: [String] = []
        #if TESTING
        far = made.withLock { $0 }
        #endif
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return far }
        var list = Array(repeating: statfs(), count: Int(count) + 4)
        let found = list.withUnsafeMutableBufferPointer { getfsstat($0.baseAddress, Int32($0.count * MemoryLayout<statfs>.stride), MNT_NOWAIT) }
        for disk in list.prefix(max(0, Int(found))) where disk.f_flags & UInt32(MNT_LOCAL) == 0 {
            far.append(withUnsafeBytes(of: disk.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) })
        }
        return far
    }
    /// Whether a whole path leads to one of them, also behind a link.
    static func holds(_ path: String) -> Bool {
        let far = Set(mounts().map { $0.lowercased() })
        guard !far.isEmpty else { return false }
        var left = path.split(separator: "/").map(String.init)[...], at = "", links = 0, link = [CChar](repeating: 0, count: Int(PATH_MAX))
        while let part = left.popFirst() {
            if part == "." { continue }
            if part == ".." { at = (at as NSString).deletingLastPathComponent; if at == "/" { at = "" }; continue }
            let next = at + "/" + part
            if far.contains(next.lowercased()) { return true }
            // What is asked here is the folder that the name is in, and that is on this Mac.
            let length = readlink(next, &link, link.count)
            guard length > 0 else { at = next; continue }
            let to = String(decoding: link.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            links += 1
            // A circle leads nowhere.
            guard links <= 32 else { return false }
            if to.hasPrefix("/") { at = "" }
            left = (to.split(separator: "/").map(String.init) + left)[...]
        }
        return false
    }
}

/// Which places may be asked about, for a chat in `project`.
struct OutsideRules: Sendable {
    let project: String
    let home: String
    private let homes: [String]
    /// Where programs keep what is temporary: wide, and open below.
    private let temporary: [String]

    init(project: String, home: String = Fence.home, temporary: [String] = [NSTemporaryDirectory(), "/tmp", "/var/tmp"]) {
        self.project = FarDisk.holds(project) ? project : TurnUndo.real(project)
        self.home = TurnUndo.real(home)
        homes = Array(Set([home, NSHomeDirectory()].map(TurnUndo.real)))
        self.temporary = temporary.map(TurnUndo.real)
    }

    func inside(_ path: String) -> Bool { Fence.within(path, project) }

    /// The system's folders and the apps'.
    private static let system = ["/System", "/Library", "/Applications", "/Network", "/usr", "/bin", "/sbin", "/opt", "/etc", "/private/etc", "/var", "/private/var", "/dev", "/cores"]
    /// Never asked about, nor anything in it.
    func closed(_ path: String) -> Bool {
        if path.lowercased().split(separator: "/").contains(where: { $0.hasSuffix(".app") }) { return true }
        if !temporary.contains(where: { Fence.within(path, $0) }), Self.system.contains(where: { Fence.within(path, $0) }) { return true }
        return homes.contains { home in
            guard Fence.within(path, home), path.count > home.count else { return false }
            let below = path.dropFirst(home.count).split(separator: "/"), first = below.first?.lowercased() ?? ""
            // A file such as ~/.zshrc is one that a person wants to know of. A folder with such a name is a program's.
            return ["library", "applications"].contains(first) || first.hasPrefix(".") && (below.count > 1 || Self.folder(path))
        }
    }
    /// The folders in the home folder that hold everything of a kind.
    private static let broad: Set<String> = ["desktop", "documents", "downloads", "movies", "music", "pictures", "public", "sites", "developer", "projects", "code", "src",
                                             "dev", "repos", "git", "github", "work", "workspace", "workspaces"]
    /// Asked about only by the name of a file in it.
    func wide(_ path: String) -> Bool {
        if Fence.within(project, path) || (temporary + homes).contains(where: { Fence.within($0, path) }) { return true }
        let parent = (path as NSString).deletingLastPathComponent
        if parent == "/" || parent == "/Volumes" { return true }
        return homes.contains { $0.lowercased() == parent.lowercased() } && Self.broad.contains((path as NSString).lastPathComponent.lowercased())
    }
    /// Where macOS asks the person before a program may look: nothing there is looked at before a command has run, which macOS then asked about
    /// itself. The project's own folder it has asked about already.
    func guarded(_ path: String) -> Bool {
        let folders = homes.flatMap { home in ["Desktop", "Documents", "Downloads"].map { home + "/" + $0 } } + ["/Volumes"]
        return folders.contains { Fence.within(path, $0) && !Fence.within(project, $0) }
    }
    private static let kept: Set<String> = [".git", "node_modules", "bower_components", ".venv", "__pycache__", ".build", "deriveddata", ".ds_store"]
    func leftOut(_ path: String) -> Bool { path.lowercased().split(separator: "/").contains { Self.kept.contains(String($0)) } }

    /// The path that a word of a command stands for, run in `folder`. Nil for a word that is none, and for a place that isn't asked
    /// about. `bare`: also a name alone, as `touch notes.txt` has it.
    func place(_ word: String, in folder: String?, bare: Bool = false) -> String? {
        var word = Substring(word)
        // --out=../site
        if word.hasPrefix("-") {
            guard let equals = word.firstIndex(of: "=") else { return nil }
            word = word[word.index(after: equals)...]
        }
        // What the shell fills in may be anything: the folder before it is what is known.
        if let open = word.firstIndex(of: OutsideLine.unknown) {
            guard let slash = word[..<open].lastIndex(of: "/"), slash > word.startIndex else { return nil }
            word = word[..<slash]
        }
        guard !word.isEmpty, word.count <= 1_000, !word.contains("://"), !word.contains(where: \.isNewline),
              bare || word.contains("/") || word == "..", !word.prefix(while: { $0 != "/" }).contains(":"),
              let path = Self.whole(String(word), in: folder) else { return nil }
        return inside(path) || closed(path) || wide(path) ? nil : path
    }
    /// A path as it is on the disk, but for its own name, which may be a link's. Nil for one on a disk on the network.
    static func whole(_ word: String, in folder: String?) -> String? {
        guard word.hasPrefix("/") || folder != nil else { return nil }
        let path = ((word.hasPrefix("/") ? word : (folder ?? "") + "/" + word) as NSString).standardizingPath
        guard path.hasPrefix("/"), path.count > 1 else { return path == "/" ? path : nil }
        guard !FarDisk.holds(path) else { return nil }
        let real = TurnUndo.real((path as NSString).deletingLastPathComponent)
        return (real == "/" ? "" : real) + "/" + (path as NSString).lastPathComponent
    }
    static func folder(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}

extension OutsidePlaces {
    /// Commands that change no file, but for where their output goes.
    private static let reads: Set<String> = ["ls", "cat", "grep", "egrep", "fgrep", "rg", "ag", "fd", "bat", "head", "tail", "wc", "diff", "cmp", "comm", "stat", "file", "tree", "du", "df",
        "echo", "printf", "true", "false", "sleep", "pwd", "which", "type", "test", "[", "[[", "sort", "uniq", "cut", "tr", "nl", "column", "less", "more", "jq", "yq", "basename", "dirname",
        "realpath", "readlink", "date", "seq", "ps", "kill", "pkill", "pgrep", "lsof", "whoami", "id", "uname", "env", "printenv", "export", "set", "unset", "local", "declare", "read", "wait",
        "exit", "return", "break", "continue", "shift", "trap", "done", "fi", "esac", "}", "awk", "gawk", "md5", "shasum", "strings", "xxd", "open", "say", "mdfind", "ping", "dig", "shellstar-browser"]
    private static let gitReads: Set<String> = ["status", "log", "diff", "show", "rev-parse", "ls-files", "ls-tree", "ls-remote", "blame", "grep", "describe", "cat-file", "shortlog", "reflog",
        "help", "version"]
    /// Commands whose words are the files that they change: nothing else in the folder they run in is asked about.
    private static let exact: Set<String> = ["touch", "rm", "rmdir", "unlink", "mkdir", "chmod", "chown", "truncate", "tee", "sed", "mv", "cp", "ln", "install", "ditto", "rsync", "scp"]
    /// Of these the last word is changed, and the others are only read.
    private static let copies: Set<String> = ["cp", "ln", "install", "ditto", "rsync", "scp"]
    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh"]
    private static let interpreters: Set<String> = ["python", "python3", "node", "ruby", "perl", "php", "deno", "bun", "tsx", "ts-node", "osascript", "swift", "source", "."]
    /// What stands before a command and is none itself.
    private static let before: Set<String> = ["if", "then", "else", "elif", "do", "while", "until", "!", "{", "time", "nohup", "exec", "command", "builtin", "sudo", "caffeinate", "timeout",
        "gtimeout", "nice", "xargs", "setsid", "noglob", "npx", "uv", "uvx", "run", "poetry", "pipenv"]

    /// The places that a command names, which runs in `folder`. `before`: it has not run yet.
    static func of(_ line: String, in folder: String? = nil, _ rules: OutsideRules, before: Bool = false) -> OutsidePlaces {
        var places = OutsidePlaces()
        places.early = before
        let start: String? = if let folder { FarDisk.holds(folder) ? nil : TurnUndo.real(folder) } else { rules.project }
        places.take(line, in: start, rules, script: false, depth: 0)
        return places
    }

    /// What a command does with a file that it names.
    private enum Does { case uses, takes, edits, writes }
    private mutating func add(_ word: String, in folder: String?, _ rules: OutsideRules, bare: Bool, script: Bool, _ does: Does = .uses) {
        guard script ? scripted.count < Self.most : !more, let place = rules.place(word, in: folder, bare: bare) else { return }
        if !script, named.count >= Self.most {
            // One in a folder that is asked about is not lost.
            if !named.contains(where: { Fence.within(place, $0) }) { more = true }
            return
        }
        // What lies behind a link goes by where it leads. The link itself may be what is changed.
        let real = TurnUndo.real(place)
        // And a name in other letters goes by those that the disk has.
        for place in real.lowercased() == place.lowercased() ? [real] : rules.inside(real) || rules.closed(real) || rules.wide(real) ? [place] : [place, real] {
            guard !script else { scripted.insert(place); continue }
            let first = named.insert(place).inserted
            if does != .takes { taken.remove(place) } else if first { taken.insert(place) }
            if does != .edits { edited.remove(place) } else if first { edited.insert(place) }
            if does == .writes || does == .edits { written.insert(place) }
        }
    }

    /// `beside`: the folder that the script lies in whose text this is.
    private mutating func take(_ line: String, in start: String?, _ rules: OutsideRules, script: Bool, depth: Int, beside: String? = nil) {
        guard depth < 4 else { return }
        var folder = start, folders: [String?] = []
        for part in OutsideLine.parts(line, home: rules.home, beside: beside) {
            switch part {
            case .opens: folders.append(folder)
            case .closes: folder = folders.popLast() ?? folder
            case .inner(let line): take(line, in: folder, rules, script: script, depth: depth + 1, beside: beside)
            case .step(let step):
                if step.leaves, !script { leaves = true }
                for word in step.into { add(word, in: folder, rules, bare: true, script: script, .writes) }
                if !step.words.isEmpty { take(step, in: &folder, rules, script: script, depth: depth) }
            }
        }
    }

    private mutating func take(_ step: OutsideLine.Step, in folder: inout String?, _ rules: OutsideRules, script: Bool, depth: Int) {
        var words = step.words[...]
        // `FOO=1 sudo -n timeout 10 make`
        while let first = words.first {
            let name = (first as NSString).lastPathComponent
            if OutsideLine.assigns(first) { words = words.dropFirst(); continue }
            guard Self.before.contains(name) || name == "env" && words.count > 1 else { break }
            words = words.dropFirst().drop { $0.hasPrefix("-") }
            if name.hasSuffix("timeout") { words = words.dropFirst() }
        }
        guard let first = words.first, !["for", "case", "function", "select"].contains(first) else { return }
        let name = (first as NSString).lastPathComponent, rest = Array(words.dropFirst()), operands = rest.filter { !$0.hasPrefix("-") }, place = folder
        /// The folder it runs in, where that is outside.
        let away = place.flatMap { rules.inside($0) ? nil : $0 }

        if name == "cd" || name == "pushd" {
            let word = operands.first ?? rules.home
            folder = word.contains(OutsideLine.unknown) ? nil : OutsideRules.whole(word, in: folder).map(TurnUndo.real)
            return
        }
        let shell = Self.shells.contains(name), program = Self.interpreters.contains(name)
        if shell, let index = rest.firstIndex(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("c") }), rest.indices.contains(index + 1) {
            return take(rest[index + 1], in: place, rules, script: script, depth: depth + 1)
        }
        if shell || program || first.contains("/") {
            var left = operands
            if !shell, !program {
                read(first, in: place, rules, shell: nil, depth: depth)
            } else if program, let index = rest.firstIndex(where: { ["-c", "-e", "--eval", "-p"].contains($0) }), rest.indices.contains(index + 1) {
                paths(in: rest[index + 1], in: place, beside: nil, rules)
                left.removeAll { $0 == rest[index + 1] }
            } else if !left.isEmpty {
                read(left.removeFirst(), in: place, rules, shell: shell, depth: depth)
            } else if let input = step.input {
                if shell { take(input, in: place, rules, script: script, depth: depth + 1) } else { paths(in: input, in: place, beside: nil, rules) }
            }
            // perl -pi -e 's/a/b/' ../site/site.conf
            let edits = name == "perl" && rest.contains { $0.wholeMatch(of: /-[a-z0-9]*i(\..*)?/) != nil }
            for word in left { add(word, in: place, rules, bare: false, script: script, edits ? .edits : .uses) }
            if let away { add(away, in: nil, rules, bare: false, script: script) }
            return
        }
        if Self.reads.contains(name) || name == "find" && !rest.contains(where: { ["-delete", "-exec", "-execdir", "-ok"].contains($0) })
            || name == "sed" && !rest.contains(where: { $0.hasPrefix("-i") || $0.hasPrefix("--in-place") || $0.wholeMatch(of: /-[nErlsu]*i.*/) != nil }) { return }
        if name == "git" {
            var words = rest[...], place = place
            while let word = words.first, word.hasPrefix("-") {
                words = words.dropFirst()
                guard word == "-C" || word == "-c", let value = words.popFirst() else { continue }
                if word == "-C" { place = value.contains(OutsideLine.unknown) ? nil : OutsideRules.whole(value, in: place).map(TurnUndo.real) }
            }
            guard let command = words.popFirst(), !Self.gitReads.contains(command) else { return }
            if let place, !rules.inside(place) { add(place, in: nil, rules, bare: false, script: script) }
            for word in words where !word.hasPrefix("-") { add(word, in: place, rules, bare: command == "clone" || command == "init", script: script) }
            return
        }
        if Self.exact.contains(name) {
            let copies = Self.copies.contains(name)
            let taken = ["rm", "unlink"].contains(name) ? operands.count : name == "mv" ? operands.count - 1 : 0
            for (index, word) in operands.enumerated() where !copies || index == operands.count - 1 { add(word, in: place, rules, bare: true, script: script, index < taken ? .takes : name == "sed" ? .edits : ["rmdir", "chmod", "chown"].contains(name) ? .uses : .writes) }
            // Into a folder: by the names that come to lie there, as the folder may be a wide one.
            guard copies || name == "mv", operands.count > 1, let target = operands.last, !target.contains(OutsideLine.unknown),
                  operands.count > 2 || target.hasSuffix("/") || OutsideRules.whole(target, in: place).map(OutsideRules.folder) == true else { return }
            for word in operands.dropLast() where !word.contains(OutsideLine.unknown) && !word.hasSuffix("/") {
                add(target + "/" + (word as NSString).lastPathComponent, in: place, rules, bare: true, script: script, .writes)
            }
            return
        }
        for word in rest { add(word, in: place, rules, bare: away.map(rules.wide) == true, script: script) }
        if let away { add(away, in: nil, rules, bare: false, script: script) }
    }

    // MARK: The script a command runs

    /// Reads a script for the places in it. `shell`: whether it is one for a shell; nil when its first line says so.
    private mutating func read(_ word: String, in folder: String?, _ rules: OutsideRules, shell: Bool?, depth: Int) {
        guard !word.contains(OutsideLine.unknown), let path = OutsideRules.whole(word, in: folder), !rules.closed(path), !(early && rules.guarded(path)) else { return }
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= 1_000_000,
              let data = fm.contents(atPath: path), !data.prefix(8_000).contains(0) else { return }
        let text = String(decoding: data, as: UTF8.self), head = text.prefix { !$0.isNewline }
        let shell = shell ?? (head.hasPrefix("#!") && head.split { $0 == "/" || $0 == " " }.contains { Self.shells.contains(String($0)) })
        let beside = (path as NSString).deletingLastPathComponent
        if shell { take(text, in: folder, rules, script: true, depth: depth + 1, beside: beside) } else { paths(in: text, in: folder, beside: beside, rules) }
    }
    /// The paths written out in a program's text, but for its comments: whole ones, and those from the home folder or the folder above.
    private mutating func paths(in text: String, in folder: String?, beside: String?, _ rules: OutsideRules) {
        var found = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.drop(while: \.isWhitespace)
            guard line.contains("/"), line.count <= 2_000, !["#", "//", "*", "/*"].contains(where: words.hasPrefix) else { continue }
            for match in line.matches(of: /(?:~|\.\.)?(?:\/[^\s'"`<>|;:,(){}\[\]*?$\\\/]+)+\/?/) {
                if match.range.lowerBound > line.startIndex {
                    let left = line[line.index(before: match.range.lowerBound)]
                    if left.isLetter || left.isNumber || "._-~/:".contains(left) { continue }
                }
                found += 1
                guard found <= 400 else { return }
                let word = match.output.hasPrefix("~") ? rules.home + match.output.dropFirst() : String(match.output)
                // A path from the folder above may be meant from where the program runs, or from where its text lies.
                for from in match.output.hasPrefix("..") ? [folder, beside] : [folder] where from != nil { add(word, in: from, rules, bare: false, script: true) }
            }
        }
    }
}

/// A command's line, read as far as its places need it: its steps with their words, and where their output goes. A shell does a great
/// deal more; whatever only that knows is `unknown` here.
enum OutsideLine {
    /// Stands for a variable's value, the names that a pattern finds, and what another command prints.
    static let unknown: Character = "\u{0}"

    struct Step: Equatable {
        var words: [String] = []
        var into: [String] = []
        /// What stands under the command for the program to read: `<<EOF`.
        var input: String?
        /// The next step begins without waiting for this one.
        var leaves = false
    }
    enum Part: Equatable {
        case step(Step)
        /// `$(…)`
        case inner(String)
        /// A shell of its own, which goes to other folders for itself alone.
        case opens, closes
    }
    /// `NAME=value`, before a command or alone.
    static func assigns(_ word: String) -> Bool {
        guard let equals = word.utf8.firstIndex(of: UInt8(ascii: "=")), let first = word.first, first == "_" || first.isLetter else { return false }
        return word[..<equals].allSatisfy { $0 == "_" || $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    static func parts(_ line: String, home: String, beside: String? = nil) -> [Part] {
        var reader = Reader(line, home, beside)
        reader.read()
        return reader.parts
    }

    private struct Reader {
        private(set) var parts: [Part] = []
        private let text: [Character], home: String, beside: String?
        private var values: [String: String]
        private var at = 0, step = Step(), word = "", open = false
        private enum Next { case into, passed, mark(tabs: Bool) }
        /// The next word is where the output goes, or is no word of the command's.
        private var next: Next?
        /// The texts that stand under this line, each up to its mark, with the step that reads it: nil while that is not whole.
        private var under: [(mark: String, tabs: Bool, step: Int?)] = []

        init(_ line: String, _ home: String, _ beside: String?) {
            text = Array(line)
            self.home = home
            self.beside = beside
            values = ["HOME": home, "TMPDIR": NSTemporaryDirectory(), "PWD": "."]
        }
        private var here: Character? { at < text.count ? text[at] : nil }
        private mutating func takes(_ mark: Character) -> Bool {
            guard here == mark else { return false }
            at += 1
            return true
        }

        /// The word is whole.
        private mutating func close() {
            guard open else { return }
            switch next {
            case .into: step.into.append(word)
            case .mark(let tabs): under.append((word, tabs, nil))
            case .passed: break
            case nil:
                if OutsideLine.assigns(word), step.words.allSatisfy({ OutsideLine.assigns($0) || $0 == "export" }) {
                    let halves = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    values[String(halves[0])] = String(halves[1])
                }
                step.words.append(word)
            }
            (word, open, next) = ("", false, nil)
        }
        /// So is the step.
        private mutating func end(leaves: Bool = false) {
            close()
            next = nil
            // `(…) &` leaves what is in the brackets.
            if !step.words.isEmpty || !step.into.isEmpty || leaves {
                step.leaves = leaves
                parts.append(.step(step))
            }
            for index in under.indices where under[index].step == nil { under[index].step = parts.count - 1 }
            step = Step()
        }
        /// At a line's end: what stands under it is for the programs in it.
        private mutating func below() {
            for (mark, tabs, index) in under {
                var lines: [String] = []
                while at < text.count {
                    let stop = text[at...].firstIndex(where: \.isNewline) ?? text.count, line = String(text[at ..< stop])
                    at = min(stop + 1, text.count)
                    if (tabs ? String(line.drop { $0 == "\t" }) : line) == mark { break }
                    lines.append(line)
                }
                if let index, parts.indices.contains(index), case .step(var step) = parts[index] {
                    step.input = lines.joined(separator: "\n")
                    parts[index] = .step(step)
                }
            }
            under = []
        }
        /// The text up to the bracket that closes the one just passed.
        private mutating func inner(_ left: Character, _ right: Character) -> String {
            var depth = 1, inner = "", quote: Character?
            while let next = here {
                at += 1
                if next == "\\", quote != "'", let more = here {
                    inner += [next, more]
                    at += 1
                    continue
                }
                if let open = quote { if next == open { quote = nil } } else if next == right {
                    depth -= 1
                    if depth == 0 { break }
                } else if next == left { depth += 1 } else if next == "'" || next == "\"" { quote = next }
                inner.append(next)
            }
            return inner
        }
        /// What a command prints, for the few by which a script finds its own place: `$(cd "$(dirname "$0")/.." && pwd)`.
        private func printed(by line: String) -> String? {
            let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "pwd" || line == "pwd -P" { return "." }
            if line.wholeMatch(of: /dirname\s+(--\s+)?"?\$(0|\{0\}|BASH_SOURCE|\{BASH_SOURCE(\[0\])?\})"?/) != nil { return beside }
            guard let to = line.wholeMatch(of: /(?s)cd\s+(.+?)\s*(&&|;)\s*pwd(\s+-P)?/)?.output.1,
                  case .step(let step)? = OutsideLine.parts("cd " + to, home: home, beside: beside).last(where: { if case .step = $0 { true } else { false } }) else { return nil }
            let words = step.words.filter { $0 != "--" }
            return words.count == 2 && !words[1].contains(OutsideLine.unknown) ? words[1] : nil
        }
        /// After a `$`.
        private mutating func value() {
            open = true
            if takes("(") {
                let line = inner("(", ")")
                if let known = printed(by: line) { word += known } else {
                    parts.append(.inner(line))
                    word.append(OutsideLine.unknown)
                }
            } else if takes("{") {
                word += values[inner("{", "}")] ?? String(OutsideLine.unknown)
            } else if let first = here, first.isLetter || first == "_" {
                var name = ""
                while let next = here, next.isLetter || next.isNumber || next == "_" { name.append(next); at += 1 }
                word += values[name] ?? String(OutsideLine.unknown)
            } else if let first = here, first.isNumber || "@*#?!$-".contains(first) {
                at += 1
                word.append(OutsideLine.unknown)
            } else { word.append("$") }
        }
        private mutating func printed() {
            open = true
            parts.append(.inner(inner("`", "`")))
            word.append(OutsideLine.unknown)
        }
        private mutating func quoted() {
            open = true
            while let next = here, next != "\"" {
                at += 1
                switch next {
                case "$": value()
                case "`": printed()
                case "\\":
                    guard let escaped = here else { return }
                    at += 1
                    if escaped.isNewline { continue }
                    if !"\"\\$`".contains(escaped) { word.append(next) }
                    word.append(escaped)
                default: word.append(next)
                }
            }
            at += 1
        }

        mutating func read() {
            while let next = here {
                at += 1
                switch next {
                case "'":
                    open = true
                    while let inner = here, inner != "'" { word.append(inner); at += 1 }
                    at += 1
                case "\"": quoted()
                case "$": value()
                case "`": printed()
                case "\\":
                    guard let escaped = here else { break }
                    at += 1
                    // A line that goes on in the next.
                    if !escaped.isNewline { word.append(escaped); open = true }
                case "~" where !open && (here == nil || here == "/" || here?.isWhitespace == true): (word, open) = (home, true)
                // `[` alone is a command, and `[[`.
                case "[" where !open && (here == " " || here == "["): (word, open) = ("[", true)
                case "*", "?", "[":
                    word.append(OutsideLine.unknown)
                    open = true
                case "{" where here?.isWhitespace == false:
                    _ = inner("{", "}")
                    word.append(OutsideLine.unknown)
                    open = true
                case "#" where !open: while here?.isNewline == false { at += 1 }
                case _ where next.isNewline:
                    end()
                    below()
                case " ", "\t": close()
                case ";": end()
                case "&":
                    if takes("&") { end() } else if takes(">") {
                        close()
                        _ = takes(">")
                        self.next = .into
                    } else { end(leaves: true) }
                case "|":
                    if !takes("|") { _ = takes("&") }
                    end()
                case "(":
                    end()
                    parts.append(.opens)
                case ")":
                    end()
                    parts.append(.closes)
                case ">":
                    // The number of what is turned away is no word: `2>`.
                    if open, word.count == 1, word.first?.isNumber == true { (word, open) = ("", false) }
                    close()
                    if !takes(">") { _ = takes("|") }
                    self.next = takes("&") ? .passed : .into
                case "<":
                    close()
                    if takes("(") { parts.append(.inner(inner("(", ")"))) } else if takes("<") {
                        self.next = takes("<") ? .passed : .mark(tabs: takes("-"))
                    } else { self.next = .passed }
                default:
                    word.append(next)
                    open = true
                }
            }
            end()
            below()
        }
    }
}
