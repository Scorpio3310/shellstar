import SwiftUI
import AppKit

// The project page's row for Keep to This Folder, the line in the Chat view that says what the fence kept the chat out
// of, the two cards that tell of a chat that would not start or whose settings changed, and Check Setup's row. The
// sheet that edits the setting is in FenceSheet.swift.

/// The project page's row, in the second card: a lock, "Keep to This Folder", what it is set to, and Edit…, which opens
/// the sheet. "Not available" with a reason and no button for a harness that cannot be fenced. An orange line when the
/// chat would open in Terminal, which a fence cannot hold.
struct FenceRow: View {
    let state: PickerState
    @State private var editing = false
    /// Re-read after the sheet closes, so the row shows what was just chosen.
    @State private var reload = 0

    var body: some View {
        let availability = Fence.availability(state.tool)
        let setting = { _ = reload; return state.store.fence(for: state.path) }()
        LabeledContent {
            switch availability {
            case .available:
                HStack(spacing: 8) {
                    Text(value(setting)).foregroundStyle(.secondary).lineLimit(1)
                    Button("Edit…") { editing = true }
                        .controlSize(.small).padding(.vertical, -2)
                        .help("Choose whether chats keep to this folder")
                }
            case .pending(let why), .gateway(let why):
                Text("Not available").foregroundStyle(.secondary).help(why)
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep to This Folder")
                    if let note = note(availability) {
                        Label {
                            Text(note).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            if case .available = availability { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                        }
                        .labelStyle(FenceNoteLabel())
                    }
                }
            } icon: {
                Image(systemName: Fence.lockSymbol)
            }
        }
        .help(help(availability, setting))
        .sheet(isPresented: $editing) {
            FenceSheet(state: state) { reload += 1 }
        }
    }

    private func value(_ setting: Fence.Setting) -> String {
        switch setting.choice { case .off: "Off"; case .keep: "On"; case .keepUnasked: "On · doesn't ask" }
    }
    /// The second line under the title: why the harness can't be fenced, or that a Terminal chat can't be held.
    private func note(_ availability: Fence.Availability) -> String? {
        switch availability {
        case .gateway(let why): why
        case .pending(let why): why
        case .available: state.chatPlace == .terminal ? "Chats that open in Terminal can't be kept to a folder" : nil
        }
    }
    private func help(_ availability: Fence.Availability, _ setting: Fence.Setting) -> String {
        if case .available = availability {
            return setting.on ? "Chats change files only in this folder and in temporary folders"
                : "Chats can read and change whatever you can"
        }
        return "This harness cannot be kept to a folder"
    }
}

/// A label whose icon takes no room when it is absent, so the note lines up under the title with or without the sign.
private struct FenceNoteLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) { configuration.icon; configuration.title }
    }
}

/// The line under a turn in the Chat view: a small lock, "Kept out of N places", and a chevron that unfolds the list.
/// Each place is a monospaced path with a bar at its left and "read" or "write" at its right. Left out when the fence
/// kept the chat out of nothing a person would see.
struct FenceKeptOut: View {
    let refusals: [Fence.Refusal]
    @State private var open = false

    var body: some View {
        if !refusals.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.15)) { open.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "lock").font(.caption).accessibilityHidden(true)
                        Text(count).font(.subheadline)
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption2).accessibilityHidden(true)
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(count)
                if open {
                    ForEach(refusals) { refusal in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 1).frame(width: 2, height: 14).foregroundStyle(.tertiary)
                            Text(refusal.path).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(refusal.access == .read ? "read" : "write").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
    private var count: String { refusals.count == 1 ? "Kept out of 1 place" : "Kept out of \(refusals.count) places" }
}

/// The two cards the Chat view shows when something stopped a kept chat: it would not start because the fence did not
/// hold, or Claude Code's own settings changed to send tools outside the folder. Each is a notice with its own buttons.
enum FenceNotice {
    /// A chat that could not be kept to its folder, so it was not started.
    struct NotStarted: View {
        let folder: String
        var startAnyway: () -> Void
        var tryAgain: () -> Void
        var body: some View {
            FenceCard(symbol: "exclamationmark.triangle.fill", tint: .orange, title: "This chat was not started",
                      detail: "It could not be kept to \(URL(fileURLWithPath: folder).lastPathComponent) on this Mac: a test file outside the folder could be written.") {
                Button("Start Without It", action: startAnyway)
                Button("Try Again", action: tryAgain).keyboardShortcut(.defaultAction)
            }
        }
    }
    /// Claude Code's own MCP settings changed during a chat, so some tools would run outside the folder.
    struct SettingsChanged: View {
        var showInFinder: () -> Void
        var ok: () -> Void
        var body: some View {
            FenceCard(symbol: "exclamationmark.triangle.fill", tint: .orange, title: "Claude Code's own settings changed during this chat",
                      detail: "~/.claude.json lists other MCP servers than before. They would run outside the folder.") {
                Button("Show in Finder", action: showInFinder)
                Button("OK", action: ok).keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// The shape both cards share: a symbol, a title, a line of detail, and the buttons at the foot.
private struct FenceCard<Buttons: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    @ViewBuilder var buttons: Buttons
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).font(.title2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); buttons }.padding(.top, 2)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.25)))
        .accessibilityElement(children: .combine)
    }
}

/// Check Setup's row. Green when the fence was tried and held; a plain line while it has not been tried; orange with the
/// reason when it did not hold on this Mac. The row view and the words are here; Check Setup lists it (see the report).
struct FenceCheckRow: View {
    let trial: Fence.Trial?
    var body: some View {
        switch trial {
        case .held:
            FenceCheckLine(symbol: "checkmark.circle.fill", tint: .green, title: "Keep to This Folder holds",
                           detail: "It was tried: a chat could write in its folder and nowhere else.")
        case .failed(let why):
            FenceCheckLine(symbol: "exclamationmark.triangle.fill", tint: .orange, title: "Keep to This Folder did not hold", detail: why)
        case nil:
            FenceCheckLine(symbol: "circle", tint: .secondary, title: "Keep to This Folder", detail: "Not tried yet.")
        }
    }
}

private struct FenceCheckLine: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }
}
