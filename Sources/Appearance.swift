import SwiftUI
import AppKit

// Use the property wrapper for builds without a Swift macro host.
typealias LocalState<Value> = SwiftUI.State<Value>

enum LauncherLayout {
    static let minimum = CGSize(width: 742, height: 482)
    static let standard = CGSize(width: 836, height: 624)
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
