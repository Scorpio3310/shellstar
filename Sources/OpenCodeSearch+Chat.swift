import Foundation

extension OpenCodeSearch {
    /// The app's word to the launcher script for an OpenCode chat that can't fetch ripgrep itself (`search_path`).
    static let variable = "SHELLSTAR_SEARCH"

    /// For a chat with Block Internet or Keep to This Folder: the folder of the ripgrep that OpenCode's cache has, for the
    /// end of the chat's `PATH`, or what is missing, in a sentence. The script knows the `PATH`, and passes over both where
    /// that has one. OpenCode 2 looks at the `PATH` first as well, but brings its own along, so of it nothing is missing; of a
    /// version that isn't known nothing is claimed.
    static func word(version: String? = OpenCodePackage.version, caches: URL = caches) -> String? {
        // A link's file can have another name, and only one called rg is found on a `PATH`.
        if let program = own(caches: caches), program.lastPathComponent == "rg" { return program.deletingLastPathComponent().path }
        return version.flatMap { Int($0.prefix { $0.isASCII && $0.isNumber }) } == 1 ? missing : nil
    }
    static let missing = "OpenCode can’t search the files in this chat: it needs ripgrep, which this Mac doesn’t have, and a chat with Block Internet "
        + "or Keep to This Folder can’t fetch it. Run “brew install ripgrep” in the Terminal app, or let OpenCode search once in a chat without them."

    /// Whether a tool's failure is that of OpenCode's own search without ripgrep, as 1.19.6 and 2.6.6 say it to the model. The
    /// second is also what 2.6.6 says of a search that failed for something else.
    static func failed(_ output: String) -> Bool {
        let said = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return said == "ripgrep execution failed" || said.hasPrefix("Unable to grep for ") || said.hasPrefix("Unable to find files matching ")
    }
    /// What the chat says then, once: the model searches on in the dark, and nobody else would know.
    static let failure = "OpenCode’s search failed in this chat. If that is for want of ripgrep, which a chat with Block Internet or Keep to This Folder can’t "
        + "fetch, “brew install ripgrep” in the Terminal app brings it, and the chat finds it once it is opened again."
}
