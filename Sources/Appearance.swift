import SwiftUI
import AppKit

enum LauncherLayout {
    /// The smallest window still shows a project's rows whole above its buttons, and the standard
    /// one its three recent chats too.
    static let minimum = CGSize(width: 742, height: 520)
    static let standard = CGSize(width: 836, height: 698)
    /// The Settings window: room for each pane's rows beside the sidebar, with every row's line on one line.
    static let settings = CGSize(width: 760, height: 540)
    static let settingsMinimum = CGSize(width: 640, height: 420)
    /// The Settings window's sidebar keeps this width.
    static let settingsSidebar: CGFloat = 210
    /// What a terminal needs to be comfortable: about 110 columns and 36 lines beside the sidebar.
    static let chat = CGSize(width: 1000, height: 680)

    /// The window's frame once it has room for a chat: grown from its top left corner where it was
    /// smaller, never larger than the screen allows, and moved only as far as it takes to stay on it.
    static func roomy(_ frame: CGRect, within visible: CGRect) -> CGRect {
        guard frame.width < chat.width || frame.height < chat.height else { return frame }
        let width = min(max(frame.width, chat.width), visible.width)
        let height = min(max(frame.height, chat.height), visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - width)
        let y = min(max(frame.maxY - height, visible.minY), visible.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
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
        Appearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }
}
