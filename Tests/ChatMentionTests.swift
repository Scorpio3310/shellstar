import AppKit
import Foundation
import SwiftUI

extension Tests {
    /// The composer's `@`: the project's files as git lists them, the list that finds them as the person types, and
    /// the mentions in the text. Part of SHELLSTAR_TEST_ONLY=chatcommands.
    static func chatMentions(_ root: URL) async {
        chatMentionQuery()
        chatMentionMatch()
        chatMentionText()
        await chatMentionIndex(root)
    }

    static func chatMentionQuery() {
        check(ChatMentionMenu.query("@")?.query == "" && ChatMentionMenu.query("Look at @src/ca")?.query == "src/ca"
              && ChatMentionMenu.query("Look at\n@ca")?.query == "ca",
              "The list shows while an @ is typed at the start or after a space, with what follows it")
        check(ChatMentionMenu.query("someone@example.com") == nil && ChatMentionMenu.query("@cart.js and") == nil
              && ChatMentionMenu.query("hello") == nil && ChatMentionMenu.query(#"@"my file"#) == nil,
              "An e-mail address, a finished mention and a quoted one open no list")
    }

    static func chatMentionMatch() {
        let index = ChatFileIndex(files: ["README.md", "src/cart.js", "src/cart.test.js", "src/checkout/total.js", "docs/cart-notes.md",
                                          "assets/logo.png"], changed: ["src/cart.js", "docs/cart-notes.md"])
        check(index.paths.prefix(4) == ["assets/", "docs/", "src/", "src/checkout/"] && index.paths.count == 10,
              "The index has each file and the folders they are in: \(index.paths)")
        let all = ChatMentionMenu(index: index, query: "")
        check(all.rows.prefix(2).map(\.path) == ["docs/cart-notes.md", "src/cart.js"] && all.rows.prefix(2).allSatisfy(\.changed)
              && all.rows.dropFirst(2).prefix(2).map(\.path) == ["README.md", "assets/"],
              "With nothing typed, the changed files come first, then what is at the project's top: \(all.rows.map(\.path))")
        let cart = ChatMentionMenu(index: index, query: "cart")
        check(cart.rows.map(\.path).prefix(3) == ["src/cart.js", "docs/cart-notes.md", "src/cart.test.js"]
              && cart.rows.first?.matched == [4, 5, 6, 7],
              "A name that begins with what is typed comes first, changed files before others, and its letters are marked: \(cart.rows.map(\.path))")
        check(ChatMentionMenu(index: index, query: "chk").rows.first?.path == "src/checkout/"
              && ChatMentionMenu(index: index, query: "src/").rows.map(\.path) == ["src/cart.js", "src/", "src/cart.test.js", "src/checkout/", "src/checkout/total.js"]
              && ChatMentionMenu(index: index, query: "zzz").rows.isEmpty,
              "Letters in order find a path, a folder's path finds what is in it, and nothing matches nothing")
        let row = ChatMentionMenu.Row(path: "src/checkout/")
        check(row.folder && row.name == "checkout/" && row.place == "src/" && ChatMentionMenu.Row(path: "README.md").place == "",
              "A row says the file's name and the folder it is in")
        check(ChatFileIndex.changed(Data(" M src/cart.js\u{0}R  new.js\u{0}old.js\u{0}?? notes.md\u{0}".utf8)) == ["src/cart.js", "new.js", "notes.md"],
              "git status' changed files, a renamed one by its new name")
    }

    static func chatMentionText() {
        check(ChatMention.insert("src/cart.js", into: "Fix @ca") == "Fix @src/cart.js "
              && ChatMention.insert("My Notes/a b.md", into: "@my") == #"@"My Notes/a b.md" "#,
              "The chosen file takes the place of what was typed, in quotes when it has a space")
        let exists: (String) -> Bool = { ["src/cart.js", "My Notes/a b.md", "src/"].contains($0) }
        check(ChatMention.paths(in: #"Look at @src/cart.js, then @"My Notes/a b.md" and @src/ but not someone@example.com or @nothing"#, exists: exists)
              == ["src/cart.js", "My Notes/a b.md", "src/"],
              "The text's mentions are the files that are there, without what follows a path or an address")
        check(ChatMention.remove("src/cart.js", from: "Fix @src/cart.js now") == "Fix now"
              && ChatMention.remove("My Notes/a b.md", from: #"See @"My Notes/a b.md""#) == "See ",
              "Taking a chip away takes its mention out of the text")
    }

    /// git's list for a project in a repository: tracked and new files, without what .gitignore leaves out, the
    /// changed ones marked; and the disk's for a folder that is none.
    static func chatMentionIndex(_ root: URL) async {
        let project = root.appendingPathComponent("mention-project")
        let fm = FileManager.default
        try? fm.removeItem(at: project)
        try? fm.createDirectory(at: project.appendingPathComponent("src"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: project.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        for (path, text) in [("src/cart.js", "a"), ("README.md", "b"), (".gitignore", "secret.txt\nnode_modules/\n"), ("secret.txt", "c"),
                             ("node_modules/pkg/index.js", "d")] {
            try? text.write(to: project.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        let plain = ChatFileIndex.walk(project.path)
        check(plain.paths.contains("src/cart.js") && plain.paths.contains("secret.txt") && !plain.paths.contains { $0.hasPrefix("node_modules") }
              && !plain.paths.contains(".gitignore"),
              "A folder that is no repository has its files, without hidden ones and node_modules: \(plain.paths)")
        guard let git = Git.tool() else { return check(true, "No git here to list a repository's files") }
        func run(_ arguments: [String]) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: git)
            process.arguments = ["-C", project.path, "-c", "user.name=someone", "-c", "user.email=someone@example.com"] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        run(["init", "-q"])
        run(["add", "src/cart.js", ".gitignore"])
        run(["commit", "-q", "-m", "start"])
        try? "changed".write(to: project.appendingPathComponent("src/cart.js"), atomically: true, encoding: .utf8)
        let index = await ChatFileIndex.scan(project.path)
        check(Set(index.paths) == [".gitignore", "README.md", "src/", "src/cart.js"] && index.changed == ["src/cart.js", "README.md"],
              "In a repository the list is git's: tracked and new files, not ignored ones, the changed ones marked: \(index.paths) \(index.changed)")
        // A project in a folder of the repository: its own paths, and its own changes.
        let inner = await ChatFileIndex.scan(project.appendingPathComponent("src").path)
        check(inner.paths == ["cart.js"] && inner.changed == ["cart.js"], "A project in a folder of a repository has its own paths: \(inner.paths) \(inner.changed)")
    }
}
