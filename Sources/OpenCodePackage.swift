import Foundation
import Network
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

    /// Whether it is version 2 or later. One that is not known is taken for version 1.
    static func later(_ version: String?) -> Bool {
        version.flatMap { Int($0.prefix { $0.isASCII && $0.isNumber }) }.map { $0 != 1 } ?? false
    }

    /// What a chat of OpenCode's in `folder` gets beside `base`. A version that is not known yet is taken for one that checks.
    static func environment(folder: String, base: [String: String], version: String? = version) -> [String: String] {
        if later(version) { return [:] }
        // npm takes its variables in small and in capital letters.
        guard !base.keys.contains(where: { $0.lowercased() == variable }) else { return [:] }
        return places(folder: folder, environment: base).contains(where: missing) ? [variable: "false"] : [:]
    }

    // MARK: Without an internet that answers

    /// Where npm gets the library.
    static let registry = "registry.npmjs.org"
    /// Whether a terminal that starts now has OpenCode wait for a library that can't come: as last looked, just before the start.
    static let stranded = Mutex(false)

    /// With any plugin, the app's own hooks among them, OpenCode 1 waits before its first word until the library is there.
    /// Without an internet that goes quickly where a name is refused at once, but on a train or in a hotel nothing answers a
    /// name at all, and npm asks again and again: 169 seconds for the first answer and as long again for the conversation, on
    /// macOS 26. OpenCode 2 waits for nothing. The Chat view gives OpenCode no plugin (`HookWiring.environment`); its terminal
    /// needs it, to say what the chat does. So before a terminal starts whose OpenCode still has the library to install, the
    /// app looks whether the registry can be reached, for three seconds at most, and if not that one terminal starts without the
    /// app's plugin. OpenCode still installs the library beside the chat once it can, and the next one has the plugin again.
    static func look(folder: String, base: [String: String], version: String? = version, answers: @Sendable () async -> Bool) async {
        let lost = !proxied(base) && fetches(folder: folder, base: base, version: version) ? await !answers() : false
        stranded.withLock { $0 = lost }
    }
    /// Whether OpenCode still has its library to install for a chat in `folder`.
    static func fetches(folder: String, base: [String: String], version: String? = version) -> Bool {
        !later(version) && places(folder: folder, environment: base).contains(where: missing)
    }
    /// Whether a terminal in `folder` starts without the app's plugin.
    static func strands(folder: String, base: [String: String]) -> Bool {
        stranded.withLock { $0 } && fetches(folder: folder, base: base)
    }
    /// Behind a proxy, or with a registry of their own, a registry out of reach from here says nothing.
    private static func proxied(_ base: [String: String]) -> Bool {
        base.contains { ["https_proxy", "http_proxy", "all_proxy", "npm_config_registry", "npm_config_proxy", "npm_config_https_proxy"].contains($0.key.lowercased()) && !$0.value.isEmpty }
    }
    /// Whether npm's registry can be reached within `patience`. A name alone says too little: on a train the router answers
    /// it, and nothing comes back from beyond. The connection is closed at once, and nothing is sent on it.
    static func answers(_ name: String = registry, patience: Duration = .seconds(3), reach: @escaping @Sendable (String) async -> Bool = reaches) async -> Bool {
        let once = Mutex(false)
        return await withCheckedContinuation { said in
            @Sendable func say(_ answer: Bool) {
                if once.withLock({ let first = !$0; $0 = true; return first }) { said.resume(returning: answer) }
            }
            let asking = Task { say(await reach(name)) }
            Task {
                try? await Task.sleep(for: patience)
                say(false)
                asking.cancel()
            }
        }
    }
    @Sendable private static func reaches(_ name: String) async -> Bool {
        let connection = NWConnection(host: NWEndpoint.Host(name), port: .https, using: .tcp), once = Mutex(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { said in
                @Sendable func say(_ answer: Bool) {
                    guard once.withLock({ let first = !$0; $0 = true; return first }) else { return }
                    said.resume(returning: answer)
                    connection.cancel()
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: say(true)
                    case .waiting, .failed, .cancelled: say(false)
                    default: break
                    }
                }
                connection.start(queue: .global(qos: .userInitiated))
            }
        } onCancel: { connection.cancel() }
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
