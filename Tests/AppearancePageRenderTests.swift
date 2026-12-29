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
            for (name, pane, reading, size) in [("marker", .appearance, .marker, CGSize(width: wide, height: 980)), ("own", .appearance, .own, CGSize(width: wide, height: 1_140)),
                                                ("marker-narrow", .appearance, .marker, CGSize(width: narrow, height: 1_080)), ("own-narrow", .appearance, .own, CGSize(width: narrow, height: 1_240)),
                                                ("chats", .chats, .plain, CGSize(width: wide, height: 980)), ("general", .general, .plain, CGSize(width: wide, height: 640))] as [(String, SettingsPane, ChatReading, CGSize)] {
                let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
                state.setReading(reading)
                state.setReadingInks(inks)
                try appearancePicture(SettingsPaneView(state: state, pane: pane).frame(width: size.width, height: size.height), "\(name)-\(end)", dark)
            }
            try appearancePicture(ReadingTiles(styles: ChatReading.allCases.filter { $0 != .own }, chosen: .marker) { _ in }.frame(width: 320).padding(24), "tiles-320-\(end)", dark)
        }
    }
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
