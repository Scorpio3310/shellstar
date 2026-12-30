import AppKit
import SwiftUI

/// The pictures of the page Appearance in Settings and of the two that gave it their rows: SHELLSTAR_RENDER_ONLY=appearance Tests/render.sh
/// puts them in build/appearance. Each as wide as it is beside the sidebar, in the window's own size and in its narrowest, with Marker and with
/// Your Own, one colour of which is hard to read; and the tiles as wide as the First Steps have room for them.
extension Tests {
    @MainActor static func renderAppearance(_ store: Store) throws {
        _ = NSApplication.shared
        var inks = ChatInks.standard
        (inks.heading, inks.mark) = (ChatInks.row[3].pair, ChatInks.row[3].pair)
        inks.code = ChatInks.Pair(light: 0xC9A27E, dark: 0x7A5A3C)
        let wide = LauncherLayout.settings.width - LauncherLayout.settingsSidebar, narrow = LauncherLayout.settingsMinimum.width - LauncherLayout.settingsSidebar
        for dark in [true, false] {
            let end = dark ? "dark" : "light"
            for (name, pane, reading, size) in [("marker", .appearance, .marker, CGSize(width: wide, height: 980)), ("own", .appearance, .own, CGSize(width: wide, height: 1_240)),
                                                ("marker-narrow", .appearance, .marker, CGSize(width: narrow, height: 1_080)), ("own-narrow", .appearance, .own, CGSize(width: narrow, height: 1_400)),
                                                ("chats", .chats, .plain, CGSize(width: wide, height: 980)), ("general", .general, .plain, CGSize(width: wide, height: 640))] as [(String, SettingsPane, ChatReading, CGSize)] {
                let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
                state.setReading(reading)
                state.setReadingInks(inks)
                try appearancePicture(SettingsPaneView(state: state, pane: pane).frame(width: size.width, height: size.height), "\(name)-\(end)", dark)
            }
            // Your Own by a file: far from the ready styles, with things in it that aren't right, and one that can't be read.
            for (name, text) in [("theme", farTheme), ("theme-notes", notedTheme), ("theme-mistake", "{\n  \"base\": \"ink\"\n  \"name\": \"Evening\"\n}")] {
                let own = Store(store.dir.appendingPathComponent(name + end)), state = PickerState(store: own, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
                try own.themes.put(text, in: "Evening.json")
                try own.setTheme("Evening.json")
                state.lookAtThemes(sure: true)
                state.setReading(.own)
                try appearancePicture(SettingsPaneView(state: state, pane: .appearance).frame(width: wide, height: 1_300), "\(name)-\(end)", dark)
            }
            try appearancePicture(ReadingTiles(styles: ChatReading.allCases.filter { $0 != .own }, chosen: .marker) { _ in }.frame(width: 320).padding(24), "tiles-320-\(end)", dark)
        }
    }
    /// Serif words, a wide column and a page of its own. And one with five things that aren't right.
    static let farTheme = """
        {
          "name": "Evening Paper", "base": "marker",
          "fonts": { "words": "serif", "title": "Didot", "headings": "Avenir Next", "code": "Menlo" },
          "sizes": { "words": 1.15, "title": 1.8, "headings": [1.35, 1.15] },
          "spacing": { "line": 26, "paragraph": 16, "listIndent": 24, "columnWidth": 860 },
          "colours": {
            "page": { "light": "#EEF4EC", "dark": "#13212B" },
            "words": { "light": "#22332B", "dark": "#D5E3E8" }, "bold": { "light": "#0E1F17", "dark": "#FFFFFF" },
            "title": { "light": "#9C4312", "dark": "#F2A365" }, "headings": { "light": "#0B6E55", "dark": "#7FE0C3" }, "headingSign": { "light": "#E07A3F", "dark": "#F2A365" },
            "boldGround": { "light": "#FBE3B5", "dark": "#4A3B1E" }, "marks": { "light": "#B4531C", "dark": "#F2A365" },
            "code": { "light": "#8A2A5B", "dark": "#FFA6CF" }, "codeGround": "none", "codeFrame": { "light": "#C9B3BF", "dark": "#5C4553" },
            "link": { "light": "#0B5CD6", "dark": "#8CC4FF" }
          }
        }
        """
    private static let notedTheme = """
        {
          "name": "Evening", "base": "ink",
          "fonts": { "words": "Klingon Serif" },
          "spacing": { "line": 90, "pargraph": 16 },
          "colours": { "page": "#777777", "zebra": "#FFFFFF" }
        }
        """
    @MainActor private static func appearancePicture(_ view: some View, _ name: String, _ dark: Bool) throws {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)).environment(\.appearsActive, true).environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        window.setContentSize(host.fittingSize)
        for _ in 0 ..< 4 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15)); window.displayIfNeeded() }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return check(false, "A picture has room") }
        appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/appearance")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        check(true, "Drew \(name): \(Int(host.bounds.width)) x \(Int(host.bounds.height))")
    }
}
