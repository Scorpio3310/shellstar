import Foundation

extension Tests {
    /// Where the person's own ripgrep is, and putting it where a shut-in OpenCode looks.
    static func openCodeSearch(_ temp: URL) throws {
        let manager = FileManager.default, root = temp.appendingPathComponent("opencode-search"), caches = root.appendingPathComponent("caches")
        func program(_ path: String, _ words: String, mode: Int = 0o755) throws {
            let url = root.appendingPathComponent(path)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(words.utf8).write(to: url)
            try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        }
        func own(_ path: String? = nil) -> String? {
            OpenCodeSearch.own(path: path, caches: caches).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        let none = own(root.path + "/nowhere:relative/bin")
        try program("caches/opencode/bin/ripgrep/9.0.0-a/rg", "nine")
        try program("caches/opencode/bin/ripgrep/16.0.0-b/rg", "sixteen")
        let newest = own()
        try program("caches/opencode/bin/rg", "plain", mode: 0o644)
        let unfit = own()
        try program("caches/opencode/bin/rg", "plain")
        let plain = own()
        try program("brew/Cellar/rg", "brew")
        try manager.createDirectory(at: root.appendingPathComponent("brew/bin"), withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: root.appendingPathComponent("brew/bin/rg"), withDestinationURL: root.appendingPathComponent("brew/Cellar/rg"))
        let named = own(root.path + "/nowhere:" + root.path + "/brew/bin")
        check(none == nil && newest == "sixteen" && unfit == "sixteen" && plain == "plain" && named == "brew",
              "The person's own ripgrep is found on the PATH, behind a link too, else in OpenCode's cache by either version's name for it, the newest")
        let folder = root.appendingPathComponent("given/opencode/bin"), found = OpenCodeSearch.own(path: root.path + "/brew/bin", caches: caches)
        let first = found.map { OpenCodeSearch.put($0, in: folder) }, again = found.map { OpenCodeSearch.put($0, in: folder) }
        let target = folder.appendingPathComponent("rg")
        check(first == true && again == true && manager.isExecutableFile(atPath: target.path) && ProjectNeeds.kind(target.path) == .file
              && (try? String(contentsOf: target, encoding: .utf8)) == "brew"
              && !OpenCodeSearch.put(root.appendingPathComponent("nothing"), in: root.appendingPathComponent("other")),
              "It is put there as a copy of its own, a program and no link, as often as asked")
    }
}
