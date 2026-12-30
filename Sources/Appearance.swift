import SwiftUI
import AppKit

/// macOS gives every line of text more height where the Mac's list of languages has one with tall signs, such as Arabic, Hindi,
/// Thai or Vietnamese, in whatever place and also in an app in English: 2 or 3 points for a line of 16. What has just the
/// room for its lines asks here how much that is.
@MainActor enum TextLines {
    /// How much taller a line of body text is than its 16 points. Zero on most Macs. It is the same for as long as the app runs.
    static let extra = max(0, NSHostingView(rootView: Text("Ag").font(.body)).fittingSize.height - 16)
}

enum LauncherLayout {
    /// The smallest window still shows a project's rows whole above its buttons, and the standard
    /// one its three recent chats too. With a chat shown, the toolbar has room for the capsule with the model's name
    /// beside its four buttons.
    static let minimum = CGSize(width: 778, height: 520)
    static let standard = CGSize(width: 836, height: 698)
    /// The Settings window: room for each pane's rows beside the sidebar, with every row's line on one line. Browser for
    /// Agents, with nine rows in two sections, is the tallest pane that has to fit; Status Bar scrolls.
    static let settings = CGSize(width: 760, height: 640)
    /// The size it opens at: where lines are taller, that pane still shows all of its rows.
    @MainActor static var settingsNow: CGSize { CGSize(width: settings.width, height: settings.height + TextLines.extra * 5) }
    /// Its width is always the same. Only its height is the person's to change, down to this.
    static let settingsMinimum = CGSize(width: settings.width, height: 420)
    /// The Settings window's sidebar keeps this width.
    static let settingsSidebar: CGFloat = 210
    /// The main window as it opens for the first time: a little larger than the First Steps, so that a rim of it shows behind them.
    static let first = CGSize(width: 1080, height: 680)
    /// The window of the First Steps, and the width of its words. The example beside them has room for a chat's lines.
    static let steps = CGSize(width: 900, height: 660)
    static let stepsWords: CGFloat = 368
    /// The size of the main window as it opens for the first time on a screen with so much room.
    static func first(within visible: CGRect?) -> CGSize {
        guard let visible, visible.width > 0, visible.height > 0 else { return first }
        return CGSize(width: max(minimum.width, min(first.width, visible.width)), height: max(minimum.height, min(first.height, visible.height)))
    }
    /// Where the First Steps stand: in the middle of the main window, and whole on its screen. Where a screen has less room the height
    /// gives way, and the words scroll; the width never does.
    static func steps(over main: CGRect, within visible: CGRect) -> CGRect {
        let size = CGSize(width: steps.width, height: min(steps.height, visible.height))
        return CGRect(x: max(visible.minX, min(main.midX - size.width / 2, visible.maxX - size.width)).rounded(),
                      y: max(visible.minY, min(main.midY - size.height / 2, visible.maxY - size.height)).rounded(), width: size.width, height: size.height)
    }
    /// What a terminal needs to be comfortable: about 110 columns and 36 lines beside the sidebar.
    static let chat = CGSize(width: 1000, height: 680)

    /// The frame a window goes to as it comes out of full screen: the one it had before, where it came out smaller and its place is still
    /// on the screen. Nil where it is right as it is.
    static func returned(_ frame: CGRect, from before: CGRect, within visible: CGRect) -> CGRect? {
        guard before.width > frame.width + 1 || before.height > frame.height + 1, before.width <= visible.width, before.height <= visible.height else { return nil }
        return CGRect(x: min(max(before.minX, visible.minX), visible.maxX - before.width), y: min(max(before.minY, visible.minY), visible.maxY - before.height),
                      width: before.width, height: before.height)
    }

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

/// The agent's own colour in the browser: its pointer, the edge of the page it drives, its tab and its mark.
/// Blue, the system accent, stays the person's: their focus rings, selection and Point at Element. Violet is one
/// colour for every harness, whose name says which one it is. When the person's accent is close to violet (the
/// Purple accent), the agent's colour turns coral so that the two never meet.
enum AgentTint {
    /// The colour itself, for marks, edges and text on light fills.
    static let ns = NSColor(name: "AgentTint") { appearance in
        tone(appearance, violet: (0.52, 0.36, 0.92), violetDark: (0.69, 0.55, 1), coral: (0.86, 0.39, 0.24), coralDark: (0.97, 0.53, 0.37))
    }
    /// A deeper shade, for a filled button with white text on it: at least 4.5 to 1 against white, in the dark too.
    static let deepNS = NSColor(name: "AgentTintDeep") { appearance in
        tone(appearance, violet: (0.45, 0.29, 0.84), violetDark: (0.49, 0.35, 0.86), coral: (0.76, 0.31, 0.18), coralDark: (0.76, 0.32, 0.19))
    }
    static var color: Color { Color(nsColor: ns) }
    static var deep: Color { Color(nsColor: deepNS) }

    /// Whether the person's accent is close enough to violet that the agent takes coral: a saturated purple, as the
    /// Purple accent is. Blue, the default, and Pink, Graphite and the warm accents are not.
    nonisolated static func clashes(with accent: NSColor) -> Bool {
        guard let rgb = accent.usingColorSpace(.sRGB) else { return false }
        return rgb.saturationComponent > 0.3 && rgb.hueComponent > 0.66 && rgb.hueComponent < 0.86
    }

    private nonisolated static func tone(_ appearance: NSAppearance, violet: (CGFloat, CGFloat, CGFloat), violetDark: (CGFloat, CGFloat, CGFloat),
                                         coral: (CGFloat, CGFloat, CGFloat), coralDark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let other = clashes(with: NSColor.controlAccentColor)
        let (r, g, b) = other ? (dark ? coralDark : coral) : (dark ? violetDark : violet)
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}
