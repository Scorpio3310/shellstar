import SwiftUI
import AppKit

enum LauncherLayout {
    static let minimum = CGSize(width: 742, height: 482)
    static let standard = CGSize(width: 836, height: 624)
    static let settings = CGSize(width: 468, height: 318)
}

enum Appearance: String, CaseIterable {
    case system, light, dark
    var name: String { rawValue.capitalized }
    var style: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
    static let key = "launcherAppearance"
    static var current: Appearance {
        let defaults = UserDefaults.standard
        let previous = defaults.persistentDomain(forName: "local.omlx-claude-launcher.preview.glass")
        return Appearance(rawValue: defaults.string(forKey: key) ?? previous?[key] as? String ?? "") ?? .system
    }
}
