import SwiftUI
import AppKit

// The project page's row for Keep to This Folder, its switch in a chat's mode menu, the line in the Chat view that says
// what the fence kept the chat out of, and the card for a chat that did not start. The sheet that edits the setting is in
// FenceSheet.swift, and Check Setup's row in CheckSetup.swift.

/// The project page's row, in the second card: a lock, "Keep to This Folder", what it is set to, and Edit…, which opens
/// the sheet. "Not available" with a reason and no button for a harness that cannot be fenced. An orange line when the
/// chat would open in Terminal, which a fence cannot hold.
struct FenceRow: View {
    let state: PickerState
    @State private var editing = false

    var body: some View {
        FenceRowContent(name: state.harness.name, availability: Fence.availability(state.tool), setting: state.fence(for: state.path),
                        terminal: state.chatPlace == .terminal) { editing = true }
            .sheet(isPresented: $editing) { FenceSheet(state: state) }
            // Read again for another project or harness: the file may have changed since, by another window or by hand.
            .task(id: state.path + "\n" + state.tool) { state.setFence(state.path) }
    }
}

struct FenceRowContent: View {
    /// The harness's.
    let name: String
    let availability: Fence.Availability
    let setting: Fence.Setting
    /// New chats open in Terminal.
    var terminal = false
    var edit: () -> Void = {}

    var body: some View {
        LabeledContent {
            switch availability {
            case .available, .firstStart:
                HStack(spacing: 8) {
                    Text(value).foregroundStyle(.secondary).lineLimit(1)
                    Button("Edit…", action: edit)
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
                    if let note {
                        Label {
                            Text(note).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            if availability.offered { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        }
                        .labelStyle(FenceNoteLabel())
                    }
                }
            } icon: {
                Image(systemName: Fence.lockSymbol)
            }
        }
        .help(help)
    }

    private var value: String {
        switch setting.choice { case .off: "Off"; case .keep: "On"; case .keepUnasked: "On · doesn't ask" }
    }
    /// The second line under the title: why the harness can't be fenced, what to do first, or that a Terminal chat can't
    /// be held. The last two only matter once this is on.
    private var note: String? {
        switch availability {
        // The whole of it is the help over "Not available".
        case .gateway: "\(name) runs its tools outside the chat"
        case .pending(let why): why
        case .firstStart(let what): setting.on ? what : nil
        case .available: terminal && setting.on ? "Chats that open in Terminal can't be kept to a folder" : nil
        }
    }
    private var help: String {
        if availability.offered {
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

/// Keep to This Folder for one chat, at the end of its mode menu. Where it can't be switched it says why.
struct FenceToggle: View {
    let state: PickerState
    let chat: OpenChat
    let on: Bool
    var body: some View {
        let why = state.unfenceable(chat)
        Toggle(isOn: Binding(get: { on }, set: { state.switchFence(chat, on: $0) })) {
            Text("Keep to This Folder")
            Text(Self.note(why, on: on, folder: chat.name))
        }
        .disabled(why != nil)
    }
    /// `why`: what speaks against switching it.
    static func note(_ why: String?, on: Bool, folder: String) -> String {
        why ?? (on ? "Changes files only in \(folder)" : "Starts the chat again; the conversation stays")
    }
}

/// The line under a turn in the Chat view: a small lock, "Kept out of N places", and a chevron that unfolds the list.
/// Each place is a monospaced path with a bar at its left and "read" or "write" at its right. Left out when the fence
/// kept the chat out of nothing a person would see.
struct FenceKeptOut: View {
    let refusals: [Fence.Refusal]
    @State var open = false

    var body: some View {
        if !refusals.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.15)) { open.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "lock").font(.caption).accessibilityHidden(true)
                        Text(count).font(.callout)
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption2).accessibilityHidden(true)
                    }
                    .foregroundStyle(ChatInk.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(count)
                .accessibilityValue(open ? "open" : "closed")
                if open {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(refusals) { refusal in
                            HStack(spacing: 8) {
                                Text(refusal.path).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled)
                                Spacer(minLength: 8)
                                Text(refusal.access == .read ? "read" : "write").font(.callout)
                            }
                        }
                    }
                    .foregroundStyle(ChatInk.secondary)
                    .padding(.leading, 9)
                    .overlay(alignment: .leading) { Rectangle().fill(ChatColumn.line).frame(width: 2) }
                }
            }
        }
    }
    private var count: String { refusals.count == 1 ? "Kept out of 1 place" : "Kept out of \(refusals.count) places" }
}

/// The card the Chat view shows in place of a kept chat that did not start, with ways on of its own: once without the fence,
/// or again. The first start of a harness that sets up files of its own is nothing wrong with the fence, and is told so.
struct FenceNotice: View {
    let state: PickerState
    let chat: OpenChat
    let problem: ChatSetupProblem
    let stop: Fence.Stop

    var body: some View {
        let first = if case .firstStart = stop { true } else { false }
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: first ? "info.circle.fill" : "exclamationmark.triangle.fill").font(.system(size: 14))
                .foregroundStyle(first ? AnyShapeStyle(.tint) : AnyShapeStyle(.orange)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(problem.title).fontWeight(.semibold)
                Text(problem.words).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer()
                    if !state.alwaysKept(chat) {
                        Button(first ? "Start Once Without It" : "Start Without It") { state.startUnfenced(chat) }
                            .help("This once: the chat can read and change whatever you can")
                    }
                    // A conversation begun elsewhere is there the next time too.
                    if stop != .elsewhere { Button("Try Again") { chat.conversation?.begin() }.buttonStyle(.borderedProminent) }
                }
                .padding(.top, 6)
            }
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(problem.title)
    }
}
