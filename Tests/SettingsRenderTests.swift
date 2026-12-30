import AppKit
import SwiftUI

/// Every page of Settings whole, in the window's one width: SHELLSTAR_RENDER_ONLY=settings draws these alone, as
/// build/Preview-Settings-Whole-<page>-<Light or Dark>.png. Status Bar once more on an engine that doesn't say its speeds and with a server on
/// another computer, Engine with a long address and what was found there, and a search that finds rows of every page.
extension Tests {
    @MainActor static func renderSettings(_ store: Store, _ suffix: String, _ draw: (AnyView, String, CGSize) throws -> Void) throws {
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        state.reload()
        let whole = CGSize(width: LauncherLayout.settings.width, height: 1_180)
        func page(_ pane: SettingsPane, _ name: String? = nil, _ size: CGSize = whole) throws {
            state.settingsNavigation.show(pane)
            try draw(AnyView(SettingsView(state: state)), "Settings-Whole-" + (name ?? pane.rawValue) + "-" + suffix, size)
        }
        state.updates.phase = .current
        state.updates.checked = Calendar.current.date(bySettingHour: 14, minute: 5, second: 0, of: Date())
        for pane in SettingsPane.allCases { try page(pane) }
        try page(.statusBar, "status-bar-low", LauncherLayout.settingsMinimum)
        state.settingsNavigation.search = "chat"
        try draw(AnyView(SettingsView(state: state)), "Settings-Whole-search-" + suffix, whole)

        try store.setEngine(.ollama)
        state.reload()
        check(state.barEngine.kind == .ollama, "Settings beside a project on Ollama · " + suffix)
        try page(.statusBar, "status-bar-ollama")
        try store.setEngine(.endpoint)
        try store.saveEndpoint(EndpointSettings(url: "http://workshop-mac-studio.example.net:8080/models", preset: .generic, wires: ["chat"]))
        state.reload()
        check(!state.barEngine.local, "And beside one whose server is on another computer · " + suffix)
        try page(.statusBar, "status-bar-elsewhere")
        state.endpointFinding = EndpointEngine.finding(EndpointExamination(state: .ready, preset: .generic, unsure: [.chat], models: ["qwen", "gemma", "phi"]))
        try page(.engine, "engine-endpoint")
        state.endpointFinding = ""
        try store.saveEndpoint(nil)
        try store.setEngine(.standard)
        state.reload()
        state.settingsNavigation.show(.general)
    }
}
