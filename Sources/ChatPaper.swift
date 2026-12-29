import SwiftUI
import AppKit

// The chat's page and what stands on it: white, or dark grey, and a warm tone in the style Paper. The words' own inks are ChatReading.swift's.

/// A ground or a line on the chat's page. In a chat whose style is Paper (`ChatType.theme`) it is warm, in one with a theme of one's own what that says,
/// and everywhere else as usual: a view asks for it as for any colour, and has the one that goes with its page.
struct ChatHue: ShapeStyle {
    let usual: NSColor, paper: NSColor
    /// What a theme has in its place.
    let own: ChatGround

    func on(_ reading: ChatReading) -> NSColor { reading == .paper ? paper : usual }
    func on(_ theme: ChatTheme) -> NSColor { theme.grounds[own] ?? on(theme.base) }
    func colour(on theme: ChatTheme) -> Color { Color(nsColor: on(theme)) }
    func resolve(in environment: EnvironmentValues) -> Color { colour(on: environment.chatType.theme) }
}

/// Paper's page, and all that stands on it, made from the page's tone: so much further towards a brown on a light page, or towards a cream on a dark
/// one, as the usual grounds are darker or lighter than theirs. What is a veil of black or white, such as a command's ground, goes warm by itself.
enum ChatPaper {
    private static let light = (page: 0xF8F1E4, ink: 0xB28D4E, sheet: 0xFFFFFF), dark = (page: 0x231F1A, ink: 0xFFE8C8)

    private static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    private static func mixed(_ page: Int, _ ink: Int, _ share: Double) -> NSColor {
        rgb([16, 8, 0].reduce(0) { all, shift in
            let from = Double(page >> shift & 255), to = Double(ink >> shift & 255)
            return all | Int((from + (to - from) * share).rounded()) << shift
        })
    }
    /// A ground this much darker than a light page, and this much lighter than a dark one.
    private static func ground(_ less: Double, _ more: Double) -> NSColor { ChatColumn.shade(mixed(light.page, light.ink, less), mixed(dark.page, dark.ink, more)) }
    /// One that lies over the page, lighter than it in both.
    private static func over(_ white: Double, _ more: Double) -> NSColor { ChatColumn.shade(mixed(light.page, light.sheet, white), mixed(dark.page, dark.ink, more)) }

    static let page = ground(0, 0)
    static let card = over(0.45, 0.025), lift = over(0.6, 0.065)
    static let inset = ground(0.075, 0.04), code = ground(0.155, 0.08), bubble = ground(0.185, 0.105)
    static let line = ChatColumn.shade(rgb(0x543A16, 0.2), rgb(dark.ink, 0.15), contrast: (rgb(0x543A16, 0.6), rgb(dark.ink, 0.6)))
}
