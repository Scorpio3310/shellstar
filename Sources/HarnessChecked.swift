import SwiftUI

// Which version of each harness this app was checked with, and what is said of a newer one. A newer version is normal and
// mostly works, so it is no warning, and the words are "checked with", never "supported" or "works with". Where the Chat
// view turned out not to follow one, the harness's new chats begin in its terminal (`HarnessUnread`).

/// The versions the release was tried with.
enum HarnessChecked {
    /// The newest version of each harness that `Tests/live/run.sh` was green with, or that was tried by hand: written here
    /// at a release, and never fetched. docs/guide.md says the same versions, and a check compares the two. OpenClaw's is
    /// for its terminal, the only place it runs in.
    static let versions = [
        "claude": "2.1.353", "codex": "0.179.0", "pi": "1.10.0", "copilot": "1.0.129", "qwen": "0.30.3", "vibe": "3.2.4",
        "omp": "19.7", "goose": "1.63.0", "opencode": "1.19.6", "hermes": "1.0.4", "openclaw": "2026.12.12",
    ]
    /// The oldest version the Chat view can drive, where a try has shown that the ones before it can't be. None has yet: a
    /// version nobody tried is not said to be too old.
    static let oldest: [String: String] = [:]

    /// Whether `version` is one the app was checked with, or an older one. Of a harness that is in no table nothing is said.
    static func covers(_ version: String, of harness: String, checked: [String: String] = versions) -> Bool {
        checked[harness].map { !HarnessVersion.newer(version, than: $0) } ?? true
    }

    /// For the Harness row's tooltip, where the installed version is newer than the checked one.
    static func tooltip(_ harness: String, installed: String?, checked: [String: String] = versions) -> String? {
        guard let installed, let known = checked[harness], !covers(installed, of: harness, checked: checked) else { return nil }
        return "You have \(installed). This \(appName) was checked with \(known)."
    }

    /// The question before an update, with one sentence more when the newest version is not a checked one.
    static func question(_ harness: Harness, upgrade: Upgrade?, checked: [String: String] = versions) -> String {
        var words = ""
        if let upgrade, upgrade.harness.id == harness.id {
            words = "You have \(upgrade.installed), and \(upgrade.newest) is the newest."
            if let known = checked[harness.id], !covers(upgrade.newest, of: harness.id, checked: checked) {
                words += " This \(appName) was checked with \(known). A newer version usually works"
                    + (ChatSurface.offered(harness.id) ? "; if the Chat view can't follow it, chats open in the terminal instead." : ".")
            }
            words += "\n\n"
        }
        return words + "This runs “\(harness.update.joined(separator: " "))” in this window. "
            + "Chats that are running keep the version they started with."
    }

    /// What Check Setup says of an installed version.
    static func standing(_ harness: String, installed: String?, newest: String?, checked: [String: String] = versions) -> String {
        guard let installed else { return "Its version could not be read." }
        let latest = newest == installed
        guard let known = checked[harness] else { return latest ? "The newest version." : "" }
        if !covers(installed, of: harness, checked: checked) { return "Newer than \(known), which this \(appName) was checked with." }
        if HarnessVersion.newer(known, than: installed) { return latest ? "The newest version." : "" }
        return latest ? "The newest version, checked with this \(appName)." : "Checked with this \(appName)."
    }
}

/// The line under Harness on a project's page, and the button beside it. The harness's name stands at the row's right.
enum HarnessNote: Equatable {
    /// A newer version is out.
    case newer(String, checked: Bool)
    case old(String)
    /// The Chat view could not follow the version that is installed.
    case unfollowed(String?)

    /// What there is to say, the most pressing first. `upgrade` is the harness's newer version, where one is known, and
    /// `held` whether its new chats begin in the terminal (`HarnessUnread.holds`).
    static func of(_ harness: String, installed: String?, upgrade: Upgrade?, held: Bool, checked: [String: String] = HarnessChecked.versions,
                   oldest: [String: String] = HarnessChecked.oldest) -> HarnessNote? {
        if held { return .unfollowed(installed) }
        if let installed, let first = oldest[harness], HarnessVersion.newer(first, than: installed) { return .old(installed) }
        guard let upgrade, upgrade.harness.id == harness else { return nil }
        return .newer(upgrade.newest, checked: HarnessChecked.covers(upgrade.newest, of: harness, checked: checked))
    }

    var text: String {
        switch self {
        case .newer(let version, true): "\(version) is available"
        case .newer(let version, false): "\(version) is available, not checked yet"
        case .old(let version): "\(version) is too old for the Chat view"
        case .unfollowed(let version): "Opens in the terminal: the Chat view can't follow \(version ?? "it")"
        }
    }
    var warns: Bool { if case .newer = self { false } else { true } }
    var button: String { if case .unfollowed = self { HarnessUnread.tryAgain } else { "Update…" } }
}

/// The line, with its button.
struct HarnessNoteLine: View {
    let note: HarnessNote
    var help = ""
    var buttonHelp = ""
    let act: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if note.warns { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Warning") }
                Text(note.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .help(help)
            Button(note.button, action: act).controlSize(.mini).help(buttonHelp)
        }
        .font(.subheadline).foregroundStyle(.secondary)
    }
}
