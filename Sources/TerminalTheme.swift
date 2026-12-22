import AppKit
import SwiftTerm

/// The colours of the built-in terminal for one appearance. They are fixed sRGB values and not system
/// colours, so that a program asking for the background (OSC 11) is told exactly what is drawn.
/// Claude Code's "Auto" theme decides by that answer.
struct TerminalTheme: Equatable {
    let dark: Bool
    /// 0xRRGGBB
    let background: UInt32
    let text: UInt32
    let caret: UInt32
    let selection: UInt32
    /// The 16 ANSI colours: black, red, green, yellow, blue, magenta, cyan, white, then the bright ones.
    let palette: [UInt32]

    /// Text colours are dark enough to read on white. "White" is a grey for the same reason.
    static let light = TerminalTheme(
        dark: false, background: 0xFFFFFF, text: 0x1F1F1F, caret: 0x4A4A4A, selection: 0xB3D7FF,
        palette: [0x24292F, 0xC4261D, 0x116329, 0x7A5200, 0x0B5CD6, 0x8250DF, 0x1B7C83, 0x6E7781,
                  0x57606A, 0xA40E26, 0x1A7F37, 0x633C01, 0x0969DA, 0x9A4CD9, 0x177A8C, 0x59636E])
    /// Black is a little lighter than the background, so that it can be told from it.
    static let dark = TerminalTheme(
        dark: true, background: 0x1E1E1E, text: 0xE6E6E6, caret: 0xC8C8C8, selection: 0x3F638B,
        palette: [0x484F58, 0xFF7B72, 0x3FB950, 0xD29922, 0x58A6FF, 0xBC8CFF, 0x39C5CF, 0xB1BAC4,
                  0x8B949E, 0xFFA198, 0x56D364, 0xE3B341, 0x79C0FF, 0xD2A8FF, 0x56D4DD, 0xFFFFFF])

    static func of(dark: Bool) -> TerminalTheme { dark ? .dark : .light }
    @MainActor static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    static func color(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
    /// How far two colours are apart in brightness, from 1 (the same) to 21 (black on white), as WCAG counts it.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ value: UInt32) -> Double {
            let parts = [16, 8, 0].map { shift -> Double in
                let part = Double((value >> UInt32(shift)) & 0xFF) / 255
                return part <= 0.03928 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let one = luminance(a), other = luminance(b)
        return (max(one, other) + 0.05) / (min(one, other) + 0.05)
    }
    @MainActor func apply(to view: TerminalView) {
        view.installColors(palette.map {
            Color(red8: UInt16(($0 >> 16) & 0xFF), green8: UInt16(($0 >> 8) & 0xFF), blue8: UInt16($0 & 0xFF))
        })
        view.nativeBackgroundColor = Self.color(background)
        view.nativeForegroundColor = Self.color(text)
        view.caretColor = Self.color(caret)
        view.selectedTextBackgroundColor = Self.color(selection)
        // SwiftTerm's own is black, which is hard to read on the dark theme's blue.
        view.selectedTextForegroundColor = Self.color(text)
        // A program that asked to be told about light and dark hears of the change.
        view.updateColorScheme(dark ? .dark : .light)
    }
}
