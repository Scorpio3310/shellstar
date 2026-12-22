import Foundation
import Synchronization

/// Why a chat with OpenCode 1 could stand still in its first minute, and what the app does about it.
///
/// OpenCode 1 installs its plugin library, `@opencode-ai/plugin`, into each of its configuration folders as it starts, plugin
/// or not, until it is there. It does so in its own process, with npm's code, and npm then checks the versions of all it
/// installed against its list of known faults. OpenCode never reads the answer (`reify` in 1.19.6's `packages/core/src/npm.ts`),
/// and the check runs on the thread that also reads the chat: OpenCode then answers no message and hears no Stop, with the
/// processor busy. A chat that is ended meanwhile leaves the library uninstalled, so the next one stands still again. It is
/// the same without this app. OpenCode 2 leaves the check out (`audit: false` there), and so does the app for OpenCode 1, by
/// npm's own variable.
///
/// The commands of the chat get that variable too, and an `npm install` among them then does not say how many known faults it
/// found; `npm audit` still does. So a chat gets it only while the library is missing, and never over a value of the person's.
enum OpenCodePackage {
    static let variable = "npm_config_audit"
    static let library = "@opencode-ai/plugin"

    /// Which OpenCode is installed, as its program last said. Nil until it was asked.
    static var version: String? { current.withLock { $0 } }
    static func note(_ version: String?) { current.withLock { $0 = version } }
    private static let current = Mutex<String?>(nil)

    /// What a chat of OpenCode's in `folder` gets beside `base`. A version that is not known yet is taken for one that checks.
    static func environment(folder: String, base: [String: String], version: String? = version) -> [String: String] {
        if let major = version.flatMap({ Int($0.prefix { $0.isASCII && $0.isNumber }) }), major != 1 { return [:] }
        // npm takes its variables in small and in capital letters.
        guard !base.keys.contains(where: { $0.lowercased() == variable }) else { return [:] }
        return places(folder: folder, environment: base).contains(where: missing) ? [variable: "false"] : [:]
    }

    /// The folders OpenCode 1 installs the library in: its own, which it makes when there is none, the `.opencode` folders from
    /// the project's up to the top of its git repository, the one in the home folder, and the one the person names.
    static func places(folder project: String, environment: [String: String]) -> [String] {
        func given(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : $0 } }
        func join(_ folder: String, _ name: String) -> String { (folder as NSString).appendingPathComponent(name) }
        let home = given("HOME") ?? NSHomeDirectory()
        var hidden: [String] = [], place = URL(fileURLWithPath: project).standardizedFileURL.path
        while true {
            hidden.append(join(place, ".opencode"))
            if place == "/" || fm.fileExists(atPath: join(place, ".git")) { break }
            place = (place as NSString).deletingLastPathComponent
        }
        hidden.append(join(home, ".opencode"))
        if let named = given("OPENCODE_CONFIG_DIR") { hidden.append(named) }
        return [join(given("XDG_CONFIG_HOME") ?? join(home, ".config"), "opencode")] + hidden.filter { folder($0) }
    }
    /// Whether OpenCode 1 would install the library there: it looks for the packages' folder, and for the library in npm's lock file.
    static func missing(in place: String) -> Bool {
        let lock = (place as NSString).appendingPathComponent("package-lock.json")
        guard folder((place as NSString).appendingPathComponent("node_modules")),
              let size = (try? fm.attributesOfItem(atPath: lock))?[.size] as? Int, size < 8 << 20,
              let data = fm.contents(atPath: lock), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let root = (object["packages"] as? [String: Any])?[""] as? [String: Any] else { return true }
        return !["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"].contains { (root[$0] as? [String: Any])?[library] != nil }
    }
}
