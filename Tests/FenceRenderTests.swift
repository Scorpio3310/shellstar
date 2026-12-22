import AppKit
import SwiftUI

/// Pictures of Keep to This Folder in every state that was approved, by the names of their pictures. A menu can't be drawn
/// without a screen, so the mode menu is a picture of its real items: their words come from the app.
/// SHELLSTAR_RENDER_ONLY=fence draws these alone, as build/Preview-Fence-<name>-<Light or Dark>.png.
extension Tests {
    static func renderFence(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        func draw(_ name: String, width: CGFloat? = 460, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Fence-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func page(_ view: some View) -> some View {
            view.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        let folder = state.projects.first { $0.path.hasSuffix("/coffee-store") }?.path ?? state.projects[0].path
        let sites = (folder as NSString).deletingLastPathComponent
        defer { state.fences = [:] }

        // Its line under Project Settings….
        let gateway = Fence.availability("hermes")
        let rows = VStack(spacing: 0) {
            ProjectSettingRow(row: .fence(name: "Claude Code", availability: .available, setting: .init(.off))) {}
            ProjectSettingRow(row: .fence(name: "Claude Code", availability: .available, setting: .init(.keep))) {}
            ProjectSettingRow(row: .fence(name: "Claude Code", availability: .available, setting: .init(.keepUnasked))) {}
            ProjectSettingRow(row: .fence(name: "Hermes Agent", availability: gateway, setting: .init(.off))) {}
            ProjectSettingRow(row: .fence(name: "Claude Code", availability: .available, setting: .init(.keep), terminal: true)) {}
            ProjectSettingRow(row: .fence(name: "Claude Code", availability: .firstStart("Start Goose once with this off first. It sets up its own files at its first start."), setting: .init(.keep))) {}
        }
        try draw("project-row", rows.padding(.vertical, 6)
            .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))

        // The sheet: as approved, for Codex, and for a project that is the home folder.
        func sheet(_ path: String? = nil, tool: String = "claude") -> some View {
            FenceSheet(state: state, path: path ?? folder, tool: tool, unfolded: true)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
        }
        state.fences[folder] = Fence.Setting(.keepUnasked, also: [sites + "/design-system"])
        try draw("sheet", width: nil, sheet())
        try draw("sheet-codex", width: nil, sheet(tool: "codex"))
        try draw("sheet-home-folder", width: nil, sheet(Fence.home))

        // What a chat was kept out of, and the cards.
        let places = [Fence.Refusal(path: "~/.ssh/config", access: .read), .init(path: "~/Sites/design-system/tokens.json", access: .write), .init(path: "~/.zshrc", access: .write)]
        try draw("kept-out-line", page(VStack(alignment: .leading, spacing: 14) {
            FenceKeptOut(refusals: places)
            FenceKeptOut(refusals: places, open: true)
        }))
        let chat = OpenChat.still(folder: folder, model: state.modelID, tool: "claude", phase: .running, engine: state.engine)
        func card(_ stop: Fence.Stop, harness: String = "claude") -> some View {
            page(FenceNotice(state: state, chat: chat, problem: Fence.problem(stop, harness: harness, folder: folder), stop: stop))
        }
        try draw("not-started", card(.open))
        try draw("first-start", card(.firstStart("Start Goose once with this off first. It sets up its own files at its first start."), harness: "goose"))
        try draw("begun-without", card(.elsewhere, harness: "opencode"))

        // Mode menu A, over the composer's foot.
        let engine = FakeChatEngine(harness: "claude")
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: state.modelID, permission: .inFolder) { _ in engine }
        for (name, on, why) in [("mode-menu-a", true, nil), ("mode-menu-a-off", false, nil), ("mode-menu-codex-blocked", true, PickerState.keptByBlock)] as [(String, Bool, String?)] {
            conversation.keeping.on = { on }
            conversation.keeping.held = { on }
            let mode = conversation.permissionMode
            try draw(name, VStack(alignment: .leading, spacing: 14) {
                FenceMenuPicture(conversation: conversation, on: on, why: why, folder: "coffee-store")
                VStack(alignment: .leading, spacing: 10) {
                    Text("Reply to Claude Code…").font(.system(size: 14)).foregroundStyle(.tertiary)
                    ChatComposerFoot(state: state, chat: chat, conversation: conversation, mode: mode, running: false, sending: nil, attach: {}, send: {})
                }
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 9).chatLifted(radius: ChatRadius.composer)
            }.padding(16).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        }

        // Check Setup's row, as its window lists the others.
        let checked = [Checks.fence(.held), Checks.fence(.failed("A chat could write outside the folder."))].compactMap { $0 }
        try draw("check-setup", page(VStack(alignment: .leading, spacing: 12) {
            ForEach(checked, id: \.title) { row in
                Label {
                    VStack(alignment: .leading, spacing: 2) { Text(row.title); Text(row.detail).font(.subheadline).foregroundStyle(.secondary) }
                } icon: {
                    Image(systemName: row.verdict == .passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(row.verdict == .passed ? .green : .orange)
                }
            }
        }))
    }
}

/// The mode menu's items as a menu shows them.
private struct FenceMenuPicture: View {
    let conversation: ChatSessionController
    let on: Bool, why: String?, folder: String

    var body: some View {
        let current = conversation.permissionMode.permission
        VStack(alignment: .leading, spacing: 9) {
            ForEach(conversation.permissionModes) { mode in
                let needs = mode.permission == .inFolder && !on
                item(mode.title, needs ? "Needs Keep to This Folder" : mode.note, chosen: mode.permission == current, off: needs)
            }
            Divider()
            item("Keep to This Folder", FenceToggle.note(why, on: on, folder: folder), chosen: on, off: why != nil)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 368, alignment: .leading)
        .chatLifted(radius: 12)
    }
    private func item(_ title: String, _ note: String?, chosen: Bool, off: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).opacity(chosen ? 1 : 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13))
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .opacity(off ? 0.45 : 1)
    }
}
