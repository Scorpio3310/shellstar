import Foundation
import AppKit
import SwiftUI

// MARK: Code in colour

extension Tests {
    /// The words of the code and what each one is, by the language's rules.
    private static func painted(_ code: String, _ language: String) -> [String: ChatSyntax.Kind] {
        guard let rules = ChatSyntax.Rules.named(language) else { return [:] }
        let bytes = Array(code.utf8)
        var kinds: [String: ChatSyntax.Kind] = [:], settled = 0
        for token in ChatSyntax.tokens(bytes, rules, settled: &settled) {
            let text = String(decoding: bytes[token.start ..< token.end], as: UTF8.self)
            if kinds[text] == nil { kinds[text] = token.kind }
        }
        return kinds
    }

    static func chatSyntax() {
        let closure = painted("items.map { $0.price * Decimal($1) }", "swift")
        check(closure["0"] == nil && closure["1"] == nil && closure["Decimal"] == .type, "A closure's $0 is no number, and making a type is the type")
        let swift = painted("""
            @MainActor func total(_ items: [Item]) -> String {
                let sum = items.reduce(0.5) { $0 + $1.price } // the cents
                /* a "note" */ return "\\(sum) €"
            }
            #if DEBUG
            """, "swift")
        check(swift["func"] == .keyword && swift["let"] == .keyword && swift["return"] == .keyword && swift["Item"] == .type
              && swift["String"] == .type && swift["reduce"] == .call && swift["0.5"] == .number && swift["@MainActor"] == .attribute
              && swift["// the cents"] == .comment && swift[#"/* a "note" */"#] == .comment && swift[#""\(sum) €""#] == .string
              && swift["#if"] == .attribute && swift["items"] == nil && swift["sum"] == nil,
              "Swift: keywords, types, calls, numbers, attributes, comments with quotes in them, and strings past a letter that is not ASCII: \(swift)")
        let script = painted("const name = `Hello\n${who}` // greet\nexport function go(a: number) { return null }", "ts")
        check(script["const"] == .keyword && script["`Hello\n${who}`"] == .string && script["// greet"] == .comment
              && script["go"] == .call && script["number"] == .keyword && script["null"] == .keyword,
              "TypeScript: a template string over lines, and its types' words: \(script)")
        let python = painted("@cache\ndef area(r):\n    \"\"\"The area.\n    Of r.\"\"\"\n    return 3.14 * r ** 2  # pi\n", "py")
        check(python["@cache"] == .attribute && python["def"] == .keyword && python["area"] == .call
              && python["\"\"\"The area.\n    Of r.\"\"\""] == .string && python["# pi"] == .comment && python["3.14"] == .number,
              "Python: decorators, a docstring over lines and # comments: \(python)")
        let shell = painted("echo \"$HOME\" a#b 'c\\' # note\nexport PATH=$PATH:${HOME}/bin\nnpm test", "sh")
        check(shell["echo"] == .keyword && shell["\"$HOME\""] == .string && shell["'c\\'"] == .string && shell["# note"] == .comment
              && shell["#b"] == nil && shell["$PATH"] == .attribute && shell["${HOME}"] == .attribute && shell["export"] == .keyword
              && shell["test"] == nil,
              "A shell: a # in a word begins no comment, a backslash in single quotes is itself, and variables stand out: \(shell)")
        let json = painted(#"{"name": "cart", "total": 12.5, "paid": true, "items": null}"#, "json")
        check(json[#""name""#] == .key && json[#""cart""#] == .string && json["12.5"] == .number && json["true"] == .keyword,
              "JSON: keys and values apart: \(json)")
        let yaml = painted("runs-on: ubuntu-latest # where\nsteps:\n  - uses: actions/checkout@v4\n    with: { fetch-depth: 0 }", "yml")
        check(yaml["runs-on"] == .key && yaml["# where"] == .comment && yaml["uses"] == .key && yaml["fetch-depth"] == .key && yaml["0"] == .number,
              "YAML: keys with dashes, and comments: \(yaml)")
        let html = painted(#"<!-- top --><a href="/x" class='y'>Go</a>"#, "html")
        check(html["<!-- top -->"] == .comment && html["a"] == .tag && html["href"] == .attribute && html[#""/x""#] == .string
              && html["'y'"] == .string && html["Go"] == nil, "HTML: tags, their attributes and values, and comments: \(html)")
        let sql = painted("SELECT id FROM carts WHERE total > 10 -- big\n", "sql")
        check(sql["SELECT"] == .keyword && sql["FROM"] == .keyword && sql["WHERE"] == .keyword && sql["-- big"] == .comment && sql["carts"] == nil,
              "SQL's words in any case: \(sql)")
        let diff = painted("diff --git a/x b/x\n@@ -1,2 +1,2 @@\n-old\n+new\n same", "diff")
        check(diff["@@ -1,2 +1,2 @@"] == .hunk && diff["-old"] == .removed && diff["+new"] == .added && diff[" same"] == nil,
              "A diff by its lines: \(diff)")
        let toml = painted("[package]\nname = \"shop\"\n; note", "toml")
        check(toml["[package]"] == .type && toml["name"] == .key && toml["; note"] == .comment, "TOML: sections and keys: \(toml)")

        // Which language.
        let markdown = "Here:\n```swift title=\"Cart.swift\"\nlet a = 1\n```\n\n~~~python\nx = 2\n~~~\n```\nplain\n```\n```ts\nconst streaming"
        let fenced = Dictionary(ChatMarkdown.blocks(markdown).compactMap { if case .code(let code, let word) = $0.kind, !word.isEmpty { (code, word) } else { nil } }) { one, _ in one }
        check(fenced == ["let a = 1": "swift", "x = 2": "python", "const streaming": "ts"],
              "A block's language is the first word after its fence, also of one still coming: \(fenced)")
        check(ChatSyntax.language(path: "/p/src/cart.TS") == "ts" && ChatSyntax.language(path: "/p/Dockerfile") == "dockerfile"
              && ChatSyntax.language(path: "/p/README") == nil, "A diff's language is its file's")
        check(ChatSyntax.guess("#!/bin/zsh\nls") == "sh" && ChatSyntax.guess("{\n  \"a\": 1\n}") == "json"
              && ChatSyntax.guess("import SwiftUI\nstruct A: View {}") == "swift"
              && ChatSyntax.guess("Tests passed: 128\nBuild succeeded in 4.2s") == nil
              && ChatSyntax.guess("SELECT * FROM t") == "sql",
              "Without a fence's word it looks like what it is, and a program's output stays plain")

        // In colour, the text as it was.
        let code = "let café = \"naïve\" // ü\nfunc go() {}"
        let text = ChatSyntax.highlighted(code, language: "swift")
        func color(_ word: String) -> Color? { text.range(of: word).flatMap { text[$0].runs.first?.foregroundColor } }
        check(String(text.characters) == code && color("let") == ChatSyntax.colors[.keyword] && color("\"naïve\"") == ChatSyntax.colors[.string]
              && color("// ü") == ChatSyntax.colors[.comment] && color("go") == ChatSyntax.colors[.call] && color("café") == nil,
              "The coloured text is the code, each word in its colour, letters that are not ASCII too")
        let plain = ChatSyntax.highlighted("x = 1", language: "cobol")
        var ink = ChatSyntax.Ink()
        let bare = ink.take("let x = 1", language: nil).text
        check(plain.runs.allSatisfy { $0.foregroundColor == nil } && bare.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .labelColor,
              "A language without rules, or none, is plain")
        check(ChatSyntax.highlighted(code, language: "swift") == text, "The same code is coloured once")

        // Fast for long blocks.
        let line = "    let total = items.filter { $0.isPaid }.map(\\.price).reduce(0, +) // \"sum\" 42\n"
        let long = String(repeating: line, count: 1_400)
        var start = Date()
        let coloured = ChatSyntax.highlighted(long, language: "swift")
        let took = Date().timeIntervalSince(start)
        check(took < 0.5 && coloured.runs.count > 1_400 * 5, "A block of 1,400 lines is coloured fast: \(took) s")
        let huge = String(repeating: line, count: 20_000)
        start = Date()
        let cut = ChatSyntax.highlighted(huge, language: "swift")
        let hugeTook = Date().timeIntervalSince(start)
        let last = cut.runs.reversed().first { $0.foregroundColor != nil }.map { cut.utf8.distance(from: cut.startIndex, to: $0.range.upperBound) } ?? 0
        check(hugeTook < 1 && last <= ChatSyntax.most && String(cut.characters).count == huge.count,
              "Of a longer one the first \(ChatSyntax.most) bytes are coloured, and the rest shows plain: \(hugeTook) s")
        chatSyntaxStreams()
    }

    /// A block that is written word by word is read on from its last line, and comes to what it is read as a whole.
    @MainActor private static func chatSyntaxStreams() {
        let samples = [
            ("swift", "let a = \"naïve 😀\" // ü 👩‍👩‍👧\n/* over\n lines \"with\" quotes\n*/ func go() -> Item {\n  \"\"\"\n  text // no\n  \"\"\"\n}\n\n@MainActor var b = 2"),
            ("ts", "const name = `Hello\n${who} // not\n` // greet\nexport function go(a: number) {\r\n  return 'it\\'s' }\n"),
            ("py", "@cache\ndef area(r):\n    \"\"\"The area.\n    Of r.\"\"\"\n    return 3.14 * r ** 2  # pi\n"),
            ("sh", "echo \"$HOME\" a#b 'c\\' # note\nexport PATH=$PATH:${HOME}/bin \\\n  && npm test"),
            ("json", "{\n  \"name\"  : \"cart\",\n  \"total\": 12.5, /* over\n lines */ \"paid\": true\n}"),
            ("html", "<!-- top\n two --><a\n href=\"/x\n\" class='y'>Go\n</a>\n<br/>\n"),
            ("diff", "diff --git a/x b/x\n@@ -1,2 +1,2 @@\n-old\n+new\n same\n"),
            ("toml", "[package]\nname = \"\"\"\nshop\n\"\"\"\n; note\n"),
        ]
        var wrong: [String] = []
        for (language, code) in samples + samples.map({ ("", $0.1) }) {
            let language = language.isEmpty ? nil : language
            var ink = ChatSyntax.Ink(), shown = NSMutableAttributedString(), written = ""
            for letter in code.unicodeScalars {
                written.unicodeScalars.append(letter)
                let (place, end) = ink.take(written, language: language)
                shown.replaceCharacters(in: NSRange(location: place, length: shown.length - place), with: end)
                var whole = ChatSyntax.Ink()
                if !shown.isEqual(to: whole.take(written, language: language).text) { wrong.append("\(language ?? "plain"): \(written.suffix(20))"); break }
            }
            shown = NSMutableAttributedString()
        }
        check(wrong.isEmpty, "Written letter by letter, a block has at every one the colours it has read whole: \(wrong)")

        // Something else in its place, or another language, is read from the top.
        var ink = ChatSyntax.Ink()
        _ = ink.take("let a = 1\nlet b = 2\n", language: "swift")
        check(ink.take("let a = 1\nlet b = 2\nlet c", language: "swift").place == 20 && ink.take("let a = 1\nlet b = 2\nlet c", language: "ts").place == 0
              && ink.take("let c = 1\nlet b = 2\nlet c", language: "ts").place == 0, "Only a block that goes on is read on")

        // A long block: how much is read, whatever the Mac is doing.
        let words = String(repeating: "    let total = items.filter { $0.isPaid }.map(\\.price).reduce(0, +) // \"sum\" 42\n", count: 600)
            .split(separator: " ", omittingEmptySubsequences: false)
        var long = ChatSyntax.Ink(), code = "", read = 0
        for word in words {
            code += (code.isEmpty ? "" : " ") + word
            read += long.take(code, language: "swift").text.length
        }
        check(read < code.utf16.count * 20, "A block of 600 lines that comes word by word is not coloured again from the top: \(read) letters gone through for \(code.utf16.count)")
    }

    /// Code blocks of the model's words and a diff, in colour.
    static func renderChatSyntax(_ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let words = """
            The total now leaves out what was refunded:

            ```swift
            @MainActor func total(_ items: [Item]) -> Decimal {
                // Refunded items count for nothing.
                items.filter { !$0.refunded }.reduce(0) { $0 + $1.price * Decimal($1.count) }
            }
            ```

            And the test, with the fixture it reads:

            ```ts
            import { total } from "./cart"
            test("refunds", () => {
              const items = [{ price: 12.5, count: 2, refunded: true }]
              expect(total(items)).toBe(0) // nothing left
            })
            ```

            ```json
            { "currency": "EUR", "rounding": 2, "refunds": true }
            ```

            Run it with:

            ```sh
            npm test -- --watch=false  # once
            ```
            """
        let diff = DiffModel(path: "/p/src/cart.ts", hunks: [DiffModel.Hunk(oldStart: 12, newStart: 12, lines: [
            DiffModel.Line(kind: .context, text: "export function total(items: Item[]): number {"),
            DiffModel.Line(kind: .removed, text: "  return items.reduce((sum, i) => sum + i.price, 0)"),
            DiffModel.Line(kind: .added, text: "  // Refunded items count for nothing."),
            DiffModel.Line(kind: .added, text: "  return items.filter(i => !i.refunded).reduce((sum, i) => sum + i.price * i.count, 0)"),
            DiffModel.Line(kind: .context, text: "}"),
        ])])
        let view = VStack(alignment: .leading, spacing: 16) {
            ChatMarkdownView(text: words)
            ChatDiffView(diff: diff, path: true)
        }
        .padding(24)
        .frame(width: 700, alignment: .topLeading)
        .background(ChatColumn.page)
        try render(AnyView(view), "ChatSyntax-" + suffix, CGSize(width: 700, height: 760))

        // QA round 7: an ACP harness's edit, without line numbers, beside the same edit with them. A line longer than the
        // box fades at its edge.
        let old = "  return notes;\n},\nfind(text) {\n  return notes.filter((n) => n.title.includes(text));\n},\nremove(id) {\n"
        let new = old.replacingOccurrences(of: "n.title.includes(text)", with: "n.title.toLowerCase().includes(text.toLowerCase())")
        let acp = DiffModel.replacing(old, with: new, path: "src/notes.js"), numbered = DiffModel.replacing(old, with: new, path: "src/notes.js", line: 12)
        let edits = VStack(alignment: .leading, spacing: 12) {
            ChatDiffView(diff: acp)
            ChatDiffView(diff: numbered)
        }
        .padding(24)
        .frame(width: 520, alignment: .topLeading)
        .background(ChatColumn.page)
        try render(AnyView(edits), "ChatSyntax-Diff-" + suffix, CGSize(width: 520, height: 400))
    }
}
