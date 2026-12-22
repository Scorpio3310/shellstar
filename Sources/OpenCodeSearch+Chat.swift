import Foundation

extension OpenCodeSearch {
    /// The app's word to the launcher script for an OpenCode chat that can't fetch ripgrep itself (`search_path`).
    static let variable = "SHELLSTAR_SEARCH"

    /// For a chat with Block Internet or Keep to This Folder: the folder of the ripgrep that OpenCode's cache has, for the
    /// end of the chat's `PATH`, or what is missing, in a sentence. The script knows the `PATH`, and passes over both where
    /// that has one. OpenCode 2 brings its own along and gets neither; of a version that isn't known nothing is claimed.
    static func word(version: String? = OpenCodePackage.version, caches: URL = caches) -> String? {
        let major = version.flatMap { Int($0.prefix { $0.isASCII && $0.isNumber }) }
        if let major, major != 1 { return nil }
        // A link's file can have another name, and only one called rg is found on a `PATH`.
        if let program = own(caches: caches), program.lastPathComponent == "rg" { return program.deletingLastPathComponent().path }
        return major == nil ? nil : missing
    }
    static let missing = "OpenCode can’t search the files in this chat: it needs ripgrep, which this Mac doesn’t have, and a chat with Block Internet "
        + "or Keep to This Folder can’t fetch it. Run “brew install ripgrep” in Terminal, or let OpenCode search once in a chat without them."
}
