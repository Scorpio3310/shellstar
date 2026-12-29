import SwiftUI
import AppKit

/// Code in the Chat view in colour, as an editor shows it: a code block of the model's words by the language its fence
/// names (or, without one, by what the code looks like), and a diff's lines by the file's extension. One pass over the
/// code's bytes, with no grammar: its keywords, types, calls, strings, comments and numbers, which is what a reader
/// looks for. Of a long block the first `most` bytes are coloured and the rest shows plain. The colours are Xcode's, for
/// a light and a dark window, and stronger with Increase Contrast; Paper and a theme of one's own have a `Table` of theirs.
enum ChatSyntax {
    /// The most of a block that is coloured.
    static let most = 120_000

    enum Kind: CaseIterable, Sendable {
        case keyword, type, call, string, number, comment, attribute, tag, key, added, removed, hunk
    }

    struct Token: Equatable, Sendable {
        var start: Int, end: Int, kind: Kind
    }

    // MARK: Colour

    /// The colours and the letters of blocks of code: the usual ones, Paper's, or a theme's.
    struct Table: Equatable, Sendable {
        /// What tells it from others, for what is kept by a key.
        let key: String
        let inks: [Kind: NSColor], colors: [Kind: Color]
        /// All that has no colour of its own.
        let plain: NSColor
        let face: ChatFace

        static func == (one: Table, other: Table) -> Bool { one.key == other.key }
        private init(key: String, inks: [Kind: NSColor], plain: NSColor = .labelColor, face: ChatFace = .mono) {
            (self.key, self.inks, colors, self.plain, self.face) = (key, inks, inks.mapValues { Color(nsColor: $0) }, plain, face)
        }

        /// Xcode's.
        static let usual = Table(key: "", inks: Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, ink(xcode($0))) }))
        /// The same on Paper's warm grounds, where some would be a little faint: each as much darker or lighter as it needs, also on the red and the
        /// green of a diff.
        static let paper = Table(key: "paper", inks: Dictionary(uniqueKeysWithValues: Kind.allCases.map { kind in
            let page = ChatTheme.flat(ChatPaper.page, over: ChatInks.page), inset = ChatTheme.flat(ChatPaper.inset, over: page)
            let grounds = [inset, ChatTheme.flat(ChatColumn.addedGroundColor, over: inset), ChatTheme.flat(ChatColumn.removedGroundColor, over: inset)]
            func read(_ hex: UInt32, _ dark: Bool) -> UInt32 { grounds.reduce(hex) { ChatInks.mended($0, dark: dark, on: $1) } }
            return (kind, ink(ChatInks.Pair(light: read(xcode(kind).light, false), dark: read(xcode(kind).dark, true))))
        }))
        /// Another one with these for some kinds.
        init(_ base: Table, _ own: [Kind: ChatInks.Pair], plain: ChatInks.Pair?, face: ChatFace) {
            let changed = Kind.allCases.compactMap { kind in own[kind].map { "\(kind) \($0.light) \($0.dark)" } }
            self.init(key: ([base.key, face.name] + changed + (plain.map { ["plain \($0.light) \($0.dark)"] } ?? [])).joined(separator: "\u{2}"),
                      inks: base.inks.merging(own.mapValues(ink)) { $1 }, plain: plain.map(ink) ?? base.plain, face: face)
        }
    }

    /// A block's code in colour for a text view, read on from where it was as more of the block comes: a line that is
    /// over, and every comment and string begun before its end, keeps its colours whatever comes after it.
    struct Ink {
        private var code = "", language: String?, size: CGFloat = 0, table = Table.usual
        /// Where the first line begins whose colours may still change, in bytes and as a text view counts.
        private var bytes = 0, units = 0

        /// The block's end in colour, and where in the block it goes. What is before it is as it was.
        /// At another `size`, or in other colours, all of it is made again.
        @MainActor mutating func take(_ new: String, language: String?, size: CGFloat = ChatType.standard.code, table: Table = .usual) -> (place: Int, text: NSMutableAttributedString) {
            if language != self.language || size != self.size || table != self.table || !Self.goesOn(code, new) { (bytes, units) = (0, 0) }
            (code, self.language, self.size, self.table) = (new, language, size, table)
            let place = units, end = String(new[new.utf8.index(new.startIndex, offsetBy: bytes)...])
            let text = NSMutableAttributedString(string: end, attributes: ChatSyntax.plain(size, table))
            let read = Array(end.utf8.prefix(max(0, ChatSyntax.most - bytes)))
            var settled = 0, at = 0, unit = 0
            // A text view counts in UTF-16.
            func count(to offset: Int) -> Int {
                while at < offset {
                    if read[at] & 0xC0 != 0x80 { unit += read[at] >= 0xF0 ? 2 : 1 }
                    at += 1
                }
                return unit
            }
            var over: Int?
            if let rules = language.flatMap(Rules.named) {
                let tokens = ChatSyntax.tokens(read, rules, settled: &settled)
                for token in tokens {
                    if over == nil, token.start >= settled { over = count(to: settled) }
                    let start = count(to: token.start), end = min(count(to: token.end), text.length)
                    if end > start, let colour = table.inks[token.kind] {
                        text.addAttribute(.foregroundColor, value: colour, range: NSRange(location: start, length: end - start))
                    }
                }
            } else {
                settled = read.lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
            }
            units += over ?? count(to: settled)
            bytes += settled
            return (place, text)
        }

        /// Whether `new` begins with all of `old`, as a block does that is still being written.
        private static func goesOn(_ old: String, _ new: String) -> Bool {
            var old = old, new = new
            return old.withUTF8 { old in new.withUTF8 { new in old.count <= new.count && (old.isEmpty || memcmp(old.baseAddress!, new.baseAddress!, old.count) == 0) } }
        }
    }

    /// Code without a colour of its own. Its lines are left to right, whatever a comment is written in.
    @MainActor private static func plain(_ size: CGFloat, _ table: Table) -> [NSAttributedString.Key: Any] {
        [.font: table.face.font(size), .foregroundColor: table.plain, .paragraphStyle: lines]
    }
    /// One for all: a paragraph with a style of its own would be another one at every word (see `ChatShownText`).
    @MainActor private static let lines: NSParagraphStyle = {
        let lines = NSMutableParagraphStyle()
        lines.lineSpacing = 2
        lines.alignment = .left
        lines.baseWritingDirection = .leftToRight
        return lines
    }()

    /// A line of a diff of the file at `path`.
    @MainActor static func line(_ line: String, path: String, _ table: Table = .usual) -> AttributedString {
        highlighted(line, language: language(path: path), table)
    }

    /// The same line in a text for a text view, which begins with it.
    @MainActor static func ink(_ text: NSMutableAttributedString, _ line: String, language: String?, _ table: Table = .usual) {
        guard !line.isEmpty, let language, let rules = Rules.named(language) else { return }
        let bytes = Array(line.utf8.prefix(most))
        var settled = 0, at = 0, unit = 0
        // A text view counts in UTF-16.
        func count(to offset: Int) -> Int {
            while at < offset {
                if bytes[at] & 0xC0 != 0x80 { unit += bytes[at] >= 0xF0 ? 2 : 1 }
                at += 1
            }
            return unit
        }
        for token in tokens(bytes, rules, settled: &settled) {
            let start = count(to: token.start), end = min(count(to: token.end), text.length)
            if end > start, let colour = table.inks[token.kind] { text.addAttribute(.foregroundColor, value: colour, range: NSRange(location: start, length: end - start)) }
        }
    }

    /// The code in colour, by the rules of `language`, a fence's word or a file's extension. Plain for one with no rules.
    @MainActor static func highlighted(_ code: String, language: String?, _ table: Table = .usual) -> AttributedString {
        var text = AttributedString(code)
        if table.plain != .labelColor { text.foregroundColor = Color(nsColor: table.plain) }
        guard let language, let rules = Rules.named(language) else { return text }
        let key = "\(rules.name)\u{1}\(table.key)\u{1}\(code)" as NSString
        if let kept = cache.object(forKey: key) { return kept.text }
        let bytes = Array(code.utf8.prefix(most))
        var at = text.utf8.startIndex, offset = 0
        var settled = 0
        for token in tokens(bytes, rules, settled: &settled) {
            // The tokens come in order, so each index is a step on from the last.
            let start = text.utf8.index(at, offsetBy: token.start - offset)
            let end = text.utf8.index(start, offsetBy: token.end - token.start)
            text[start ..< end].foregroundColor = table.colors[token.kind]
            at = end
            offset = token.end
        }
        // The coloured text takes far more than the letters do.
        cache.setObject(Kept(text), forKey: key, cost: 1_024 + 8 * code.utf8.count)
        return text
    }

    private final class Kept {
        let text: AttributedString
        init(_ text: AttributedString) { self.text = text }
    }
    @MainActor private static let cache: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.totalCostLimit = 8 << 20
        return cache
    }()

    static var inks: [Kind: NSColor] { Table.usual.inks }
    static var colors: [Kind: Color] { Table.usual.colors }

    /// Xcode's colours for the kind, in a light and a dark window.
    private static func xcode(_ kind: Kind) -> ChatInks.Pair {
        let (light, dark): (UInt32, UInt32) = switch kind {
        case .keyword: (0x9B2393, 0xFF7AB2)
        case .type: (0x3900A0, 0xDABAFF)
        case .call: (0x326D74, 0x78C2B3)
        case .string: (0xC41A16, 0xFF8170)
        case .number: (0x1C00CF, 0xD9C97C)
        case .comment: (0x5D6C79, 0x7F8C98)
        case .attribute: (0x815F03, 0xCC9768)
        case .tag: (0x9B2393, 0xFF7AB2)
        case .key: (0x0F68A0, 0x6BDFFF)
        case .added: (0x196F2A, 0x52CF6B)
        case .removed: (0xB51C21, 0xFC746D)
        case .hunk: (0x0F68A0, 0x6BDFFF)
        }
        return ChatInks.Pair(light: light, dark: dark)
    }
    /// The colour of a pair, darker or lighter still with Increase Contrast.
    private static func ink(_ pair: ChatInks.Pair) -> NSColor {
        let (paper, night) = (ChatInks.shade(pair.light), ChatInks.shade(pair.dark))
        return NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: night
            case .accessibilityHighContrastDarkAqua: night.blended(withFraction: 0.35, of: .white) ?? night
            case .accessibilityHighContrastAqua: paper.blended(withFraction: 0.35, of: .black) ?? paper
            default: paper
            }
        }
    }

    // MARK: Which language

    /// The language of a file, by its extension or its name.
    static func language(path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        switch name.lowercased() {
        case "dockerfile", "containerfile": return "dockerfile"
        case "makefile", "gnumakefile": return "makefile"
        case "gemfile", "podfile", "rakefile", "fastfile", "brewfile": return "ruby"
        case ".env", ".gitignore", ".npmrc", ".editorconfig": return "ini"
        default: break
        }
        let ext = (name as NSString).pathExtension.lowercased()
        return ext.isEmpty ? nil : ext
    }

    /// The language that code without a fence's word looks like, or nil to show it plain: most such blocks are a
    /// program's output.
    static func guess(_ code: String) -> String? {
        let head = code.prefix(2000)
        let start = head.drop { $0.isWhitespace }
        if start.hasPrefix("#!") {
            let first = start.prefix { $0 != "\n" }
            return first.contains("python") ? "python" : first.contains("node") ? "js" : first.contains("ruby") ? "ruby" : "sh"
        }
        if start.hasPrefix("diff --git") || head.contains("\n@@ ") && head.contains("\n+") { return "diff" }
        if start.hasPrefix("{") || start.hasPrefix("["), head.contains("\":") { return "json" }
        if start.hasPrefix("<"), head.contains(">"), head.contains("</") || head.contains("/>") { return "html" }
        func has(_ words: String...) -> Bool { words.contains { head.contains($0) } }
        if has("import SwiftUI", "import Foundation", "func ") && has("let ", "var ", "struct ", "import ") { return "swift" }
        if has("fn ") && has("let mut", "-> ", "impl ", "pub ") { return "rust" }
        if has("package main", "func main()") { return "go" }
        if has("def ") && head.contains(":") || has("from ") && has(" import ") { return "python" }
        if has("const ", "function ", "=> ", "export ", "import {", "console.log") { return "ts" }
        if has("#include") { return "cpp" }
        if has("public class ", "public static void") { return "java" }
        let upper = start.prefix(12).uppercased()
        if ["SELECT ", "INSERT ", "CREATE ", "UPDATE ", "WITH ", "ALTER ", "DELETE "].contains(where: upper.hasPrefix) { return "sql" }
        return nil
    }

    // MARK: The rules

    struct Rules: Sendable {
        var name: String
        var lineComments: [[UInt8]] = []
        var blockComments: [(open: [UInt8], close: [UInt8])] = []
        var quotes: Set<UInt8> = [UInt8(ascii: "\""), UInt8(ascii: "'")]
        /// `"""` strings, which run over lines.
        var triple = false
        /// Quotes whose strings run over lines: a template literal's backtick.
        var multiline: Set<UInt8> = []
        /// A backslash takes the next character into the string.
        var escapes = true
        var keywords: Set<String> = []
        /// SQL's and a Dockerfile's words, in any case.
        var caseless = false
        /// A word that begins with a capital is a type's name.
        var types = false
        /// A word followed by `(` is a call.
        var calls = false
        /// What begins a word of another colour: `@` for an attribute or a decorator, `$` for a variable, `#` for a
        /// directive.
        var marks: Set<UInt8> = []
        /// A word or a string followed by `:` is a key, as in JSON and YAML; or followed by `=`, as in TOML.
        var keys: UInt8? = nil
        /// Words may have `-` in them, as CSS's and YAML's do.
        var dashes = false
        /// `[section]` at the start of a line, as in TOML and INI files.
        var sections = false
        /// HTML and XML: tags with their attributes.
        var markup = false
        /// A diff: each line by its first character.
        var diff = false

        static func named(_ name: String) -> Rules? { table[name.lowercased()] }

        private static func words(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }
        private static let slash = [[UInt8]("//".utf8)], hash = [[UInt8]("#".utf8)], cBlock = [([UInt8]("/*".utf8), [UInt8]("*/".utf8))]
        private static let backtick = UInt8(ascii: "`")

        static let swift = Rules(name: "swift", lineComments: slash, blockComments: cBlock, quotes: [UInt8(ascii: "\"")], triple: true,
                                 keywords: words("""
            let var func class struct enum protocol extension import return if else guard switch case default for in while repeat break \
            continue fallthrough throw throws rethrows try catch do defer as is nil true false self Self super init deinit subscript static \
            private fileprivate internal public open final override mutating nonmutating lazy weak unowned inout some any where async await \
            actor associatedtype typealias operator get set willSet didSet convenience required optional indirect nonisolated isolated \
            consuming borrowing sending package macro
            """), types: true, calls: true, marks: [UInt8(ascii: "@"), UInt8(ascii: "#")])
        static let script = Rules(name: "ts", lineComments: slash, blockComments: cBlock,
                                  quotes: [UInt8(ascii: "\""), UInt8(ascii: "'"), backtick], multiline: [backtick], keywords: words("""
            break case catch class const continue debugger default delete do else export extends finally for function if import in \
            instanceof new return super switch this throw try typeof var void while with yield let static async await of get set from as \
            true false null undefined interface type enum implements private protected public readonly declare namespace abstract keyof \
            infer satisfies is never unknown any number string boolean symbol bigint object
            """), types: true, calls: true, marks: [UInt8(ascii: "@")])
        static let python = Rules(name: "python", lineComments: hash, triple: true, keywords: words("""
            False None True and as assert async await break class continue def del elif else except finally for from global if import in \
            is lambda nonlocal not or pass raise return try while with yield match case self cls
            """), types: true, calls: true, marks: [UInt8(ascii: "@")])
        static let shell = Rules(name: "sh", lineComments: hash, keywords: words("""
            if then else elif fi case esac for while until do done in function return exit export local readonly declare unset shift \
            source alias set trap break continue cd echo printf eval exec sudo
            """), marks: [UInt8(ascii: "$")], dashes: true)
        static let json = Rules(name: "json", lineComments: slash, blockComments: cBlock, quotes: [UInt8(ascii: "\"")],
                                keywords: words("true false null"), keys: UInt8(ascii: ":"))
        static let yaml = Rules(name: "yaml", lineComments: hash, escapes: false, keywords: words("true false null yes no on off True False"),
                                keys: UInt8(ascii: ":"), dashes: true)
        static let toml = Rules(name: "toml", lineComments: hash + [[UInt8](";".utf8)], triple: true, keywords: words("true false"),
                                keys: UInt8(ascii: "="), dashes: true, sections: true)
        static let rust = Rules(name: "rust", lineComments: slash, blockComments: cBlock, quotes: [UInt8(ascii: "\"")], keywords: words("""
            as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref \
            return self Self static struct super trait true type unsafe use where while macro_rules union
            """), types: true, calls: true, marks: [UInt8(ascii: "#")])
        static let go = Rules(name: "go", lineComments: slash, blockComments: cBlock, quotes: [UInt8(ascii: "\""), UInt8(ascii: "'"), backtick],
                              multiline: [backtick], keywords: words("""
            break case chan const continue default defer else fallthrough for func go goto if import interface map package range return \
            select struct switch type var true false nil iota
            """), types: true, calls: true)
        static let c = Rules(name: "cpp", lineComments: slash, blockComments: cBlock, keywords: words("""
            auto break case char const continue default do double else enum extern float for goto if inline int long register restrict \
            return short signed sizeof static struct switch typedef union unsigned void volatile while bool true false NULL nullptr class \
            namespace template typename public private protected virtual override final new delete this throw try catch using operator \
            friend constexpr noexcept explicit mutable decltype nil YES NO self id
            """), types: true, calls: true, marks: [UInt8(ascii: "#"), UInt8(ascii: "@")])
        static let java = Rules(name: "java", lineComments: slash, blockComments: cBlock, triple: true, keywords: words("""
            abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally \
            float for if implements import instanceof int interface long native new package private protected public return short static \
            super switch synchronized this throw throws transient try void volatile while true false null var val fun object when is in out \
            override open data sealed companion lateinit internal suspend inline typealias namespace using readonly async await get set \
            yield record let def match lazy implicit trait with late required dynamic string
            """), types: true, calls: true, marks: [UInt8(ascii: "@")])
        static let php = Rules(name: "php", lineComments: slash + hash, blockComments: cBlock, keywords: words("""
            function echo return if else elseif foreach for while do as class public private protected static new array null true false \
            use namespace extends implements interface try catch throw fn match const print isset unset
            """), types: true, calls: true, marks: [UInt8(ascii: "$"), UInt8(ascii: "@")])
        static let ruby = Rules(name: "ruby", lineComments: hash, keywords: words("""
            BEGIN END alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or redo \
            rescue retry return self super then true undef unless until when while yield require require_relative attr_accessor \
            attr_reader puts private protected public lambda proc
            """), types: true, calls: true, marks: [UInt8(ascii: "@"), UInt8(ascii: "$"), UInt8(ascii: ":")])
        static let lua = Rules(name: "lua", lineComments: [[UInt8]("--".utf8)], blockComments: [([UInt8]("--[[".utf8), [UInt8]("]]".utf8))],
                               keywords: words("""
            and break do else elseif end false for function goto if in local nil not or repeat return then true until while
            """), calls: true)
        static let sql = Rules(name: "sql", lineComments: [[UInt8]("--".utf8)], blockComments: cBlock, escapes: false, keywords: words("""
            select from where and or not insert into values update set delete create table index view drop alter add column primary key \
            foreign references join left right inner outer full on as group by order having limit offset union all distinct case when then \
            else end null is in exists like between with returning default unique check constraint begin commit rollback transaction asc \
            desc count sum avg min max if true false integer int text varchar boolean date timestamp serial
            """), caseless: true)
        static let css = Rules(name: "css", blockComments: cBlock, keywords: words("!important"), marks: [UInt8(ascii: "@"), UInt8(ascii: "#")],
                               keys: UInt8(ascii: ":"), dashes: true)
        static let html = Rules(name: "html", markup: true)
        static let diff = Rules(name: "diff", diff: true)
        static let docker = Rules(name: "dockerfile", lineComments: hash, keywords: words("""
            from run cmd label expose env add copy entrypoint volume user workdir arg onbuild stopsignal healthcheck shell as
            """), caseless: true, marks: [UInt8(ascii: "$")])
        static let make = Rules(name: "makefile", lineComments: hash, escapes: false, keywords: words("""
            ifeq ifneq ifdef ifndef else endif include define endef export .PHONY
            """), marks: [UInt8(ascii: "$")], keys: UInt8(ascii: ":"), dashes: true)

        static let table: [String: Rules] = {
            var table: [String: Rules] = [:]
            func name(_ rules: Rules, _ words: String) { for word in words.split(separator: " ") { table[String(word)] = rules } }
            name(swift, "swift")
            name(script, "js javascript jsx mjs cjs ts typescript tsx mts cts")
            name(python, "py python python3 pyi")
            name(shell, "sh bash zsh shell shellscript fish ksh command")
            name(json, "json jsonc json5 jsonl geojson")
            name(yaml, "yaml yml")
            name(toml, "toml ini cfg conf properties env")
            name(rust, "rs rust")
            name(go, "go golang")
            name(c, "c h cpp c++ cc cxx hpp hh hxx objc objective-c objectivec m mm metal")
            name(java, "java kotlin kt kts scala cs csharp c# dart groovy gradle")
            name(php, "php")
            name(ruby, "rb ruby gemspec rake")
            name(lua, "lua")
            name(sql, "sql psql mysql sqlite pgsql")
            name(css, "css scss sass less")
            name(html, "html htm xhtml xml svg plist vue svelte astro xib storyboard")
            name(diff, "diff patch")
            name(docker, "dockerfile docker containerfile")
            name(make, "makefile make mk")
            return table
        }()
    }

    // MARK: The tokens

    /// The coloured stretches of the code, in order: what is between them is plain. `settled` is where the last line
    /// begins that begins outside every one of them: whatever is written on, those before it stay as they are.
    static func tokens(_ b: [UInt8], _ rules: Rules, settled: inout Int) -> [Token] {
        if rules.diff { return diffTokens(b, &settled) }
        if rules.markup { return markupTokens(b, &settled) }
        var tokens: [Token] = [], i = 0
        let n = b.count
        func letter(_ c: UInt8) -> Bool { (0x41 ... 0x5A).contains(c) || (0x61 ... 0x7A).contains(c) }
        func starts(_ c: UInt8) -> Bool { c >= 0x80 || c == 0x5F || letter(c) }
        func word(_ c: UInt8) -> Bool { starts(c) || (0x30 ... 0x39).contains(c) || rules.dashes && c == 0x2D }
        func at(_ text: [UInt8], _ k: Int) -> Bool {
            k + text.count <= n && text.indices.allSatisfy { b[k + $0] == text[$0] }
        }
        func lineEnd(_ k: Int) -> Int { var k = k; while k < n, b[k] != 0x0A { k += 1 }; return k }
        func next(_ k: Int) -> UInt8? { var k = k; while k < n, b[k] == 0x20 || b[k] == 0x09 { k += 1 }; return k < n ? b[k] : nil }
        var lineStart = true
        scan: while i < n {
            let c = b[i]
            if c == 0x0A { lineStart = true; i += 1; settled = i; continue }
            if c == 0x20 || c == 0x09 { i += 1; continue }
            let previous: UInt8 = i > 0 ? b[i - 1] : 0x0A
            defer { lineStart = false }
            if rules.sections, lineStart, c == UInt8(ascii: "[") {
                let end = lineEnd(i)
                if let close = b[i ..< end].lastIndex(of: UInt8(ascii: "]")) {
                    tokens.append(Token(start: i, end: close + 1, kind: .type)); i = close + 1; continue
                }
            }
            for (open, close) in rules.blockComments where at(open, i) {
                var k = i + open.count
                while k < n, !at(close, k) { k += 1 }
                let end = min(n, k + close.count)
                tokens.append(Token(start: i, end: end, kind: .comment)); i = end; continue scan
            }
            for marker in rules.lineComments where at(marker, i) {
                // A # in a word, as in a shell's `a#b` or `$#`, begins no comment.
                if marker == [UInt8(ascii: "#")], !(previous == 0x20 || previous == 0x09 || previous == 0x0A || previous == 0x3B) { break }
                let end = lineEnd(i)
                tokens.append(Token(start: i, end: end, kind: .comment)); i = end; continue scan
            }
            if rules.quotes.contains(c) {
                let triple = rules.triple && c != UInt8(ascii: "'") && at([c, c, c], i)
                var k = i + (triple ? 3 : 1)
                while k < n {
                    // A shell's single quotes take a backslash as it is.
                    if rules.escapes, b[k] == 0x5C, !(rules.name == "sh" && c == UInt8(ascii: "'")) { k += 2; continue }
                    if triple ? at([c, c, c], k) : b[k] == c { k += triple ? 3 : 1; break }
                    if b[k] == 0x0A, !triple, !rules.multiline.contains(c) { break }
                    k += 1
                }
                let end = min(n, k)
                let key = rules.keys.map { next(end) == $0 } ?? false
                tokens.append(Token(start: i, end: end, kind: key ? .key : .string)); i = end; continue
            }
            // Not the digits of a word, nor of `$0`.
            if (0x30 ... 0x39).contains(c) || c == 0x2E && i + 1 < n && (0x30 ... 0x39).contains(b[i + 1]), !word(previous), previous != 0x24 {
                var k = i + 1
                while k < n, word(b[k]) && b[k] != 0x2D || b[k] == 0x2E && k + 1 < n && (0x30 ... 0x39).contains(b[k + 1]) { k += 1 }
                tokens.append(Token(start: i, end: k, kind: .number)); i = k; continue
            }
            let marked = rules.marks.contains(c) && i + 1 < n && (starts(b[i + 1]) || c == UInt8(ascii: "$") && b[i + 1] == UInt8(ascii: "{"))
                && !word(previous) && previous != c
            if marked || starts(c) || c == UInt8(ascii: "!") && rules.name == "css" || c == UInt8(ascii: ".") && rules.name == "makefile" && lineStart {
                var k = i + 1
                while k < n, word(b[k]) || c == UInt8(ascii: "$") && marked && (b[k] == UInt8(ascii: "{") || b[k] == UInt8(ascii: "}")) {
                    k += 1
                    if c == UInt8(ascii: "$"), b[k - 1] == UInt8(ascii: "}") { break }
                }
                if k < n, b[k] == UInt8(ascii: "?"), rules.name == "ruby" { k += 1 }
                if marked { tokens.append(Token(start: i, end: k, kind: .attribute)); i = k; continue }
                let text = String(decoding: b[i ..< k], as: UTF8.self)
                let after = next(k)
                if rules.keywords.contains(rules.caseless ? text.lowercased() : text) {
                    tokens.append(Token(start: i, end: k, kind: .keyword))
                } else if let key = rules.keys, after == key, !(key == UInt8(ascii: ":") && k + 1 < n && b[k + 1] == key) {
                    tokens.append(Token(start: i, end: k, kind: .key))
                } else if rules.types, (0x41 ... 0x5A).contains(c) {
                    // `Decimal(1)` makes a Decimal: a type, as Xcode shows it.
                    tokens.append(Token(start: i, end: k, kind: .type))
                } else if rules.calls, after == UInt8(ascii: "(") {
                    tokens.append(Token(start: i, end: k, kind: .call))
                }
                i = k
                continue
            }
            i += 1
        }
        return tokens
    }

    /// A diff's lines by their first character: what was added, what was taken out, where each part begins, and the
    /// lines that name the files.
    private static func diffTokens(_ b: [UInt8], _ settled: inout Int) -> [Token] {
        var tokens: [Token] = [], start = 0
        while start < b.count {
            settled = start
            var end = start
            while end < b.count, b[end] != 0x0A { end += 1 }
            let line = b[start ..< end]
            let kind: Kind? = if line.starts(with: "+++".utf8) || line.starts(with: "---".utf8) || line.starts(with: "diff ".utf8)
                                    || line.starts(with: "index ".utf8) { .comment }
                else if line.starts(with: "@@".utf8) { .hunk }
                else if line.first == UInt8(ascii: "+") { .added }
                else if line.first == UInt8(ascii: "-") { .removed }
                else { nil }
            if let kind, end > start { tokens.append(Token(start: start, end: end, kind: kind)) }
            start = end + 1
        }
        if b.last == 0x0A { settled = b.count }
        return tokens
    }

    /// HTML and XML: comments, tags' names, their attributes' names and their values.
    private static func markupTokens(_ b: [UInt8], _ settled: inout Int) -> [Token] {
        var tokens: [Token] = [], i = 0
        let n = b.count
        func at(_ text: String, _ k: Int) -> Bool { let t = Array(text.utf8); return k + t.count <= n && b[k ..< k + t.count].elementsEqual(t) }
        func name(_ c: UInt8) -> Bool {
            c >= 0x80 || (0x41 ... 0x5A).contains(c) || (0x61 ... 0x7A).contains(c) || (0x30 ... 0x39).contains(c)
                || c == 0x2D || c == 0x5F || c == 0x3A || c == 0x2E
        }
        while i < n {
            if at("<!--", i) {
                var k = i + 4
                while k < n, !at("-->", k) { k += 1 }
                let end = min(n, k + 3)
                tokens.append(Token(start: i, end: end, kind: .comment)); i = end; continue
            }
            guard b[i] == UInt8(ascii: "<"), i + 1 < n, name(b[i + 1]) || b[i + 1] == UInt8(ascii: "/") || b[i + 1] == UInt8(ascii: "!")
                    || b[i + 1] == UInt8(ascii: "?") else {
                i += 1
                if b[i - 1] == 0x0A { settled = i }
                continue
            }
            var k = i + 1
            while k < n, b[k] == UInt8(ascii: "/") || b[k] == UInt8(ascii: "!") || b[k] == UInt8(ascii: "?") { k += 1 }
            let start = k
            while k < n, name(b[k]) { k += 1 }
            if k > start { tokens.append(Token(start: start, end: k, kind: .tag)) }
            // The attributes, up to the tag's end.
            while k < n, b[k] != UInt8(ascii: ">") {
                let c = b[k]
                if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") {
                    var e = k + 1
                    while e < n, b[e] != c { e += 1 }
                    let end = min(n, e + 1)
                    tokens.append(Token(start: k, end: end, kind: .string)); k = end; continue
                }
                if name(c) {
                    let s = k
                    while k < n, name(b[k]) { k += 1 }
                    tokens.append(Token(start: s, end: k, kind: .attribute)); continue
                }
                k += 1
            }
            i = k + 1
        }
        return tokens
    }
}
