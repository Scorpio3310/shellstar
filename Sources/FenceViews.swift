import SwiftUI
import AppKit

// Keep to This Folder's switch in a chat's mode menu, the line in the Chat view that says
// what the fence kept the chat out of, and the card for a chat that did not start. The sheet that edits the setting is in
// FenceSheet.swift, its place on the project's page in ProjectTray.swift, and Check Setup's row in CheckSetup.swift.

/// What is said of a kept chat's programs that its fence does not hold.
enum FenceWords {
    /// In the bar's words, the mode's and the menu's: "2 programs from before are not kept".
    static func loose(_ count: Int) -> String { count == 1 ? "1 program from before is not kept" : "\(count) programs from before are not kept" }
    /// Why Don't Ask in This Folder asks (`PickerState.whyLoose`), where no program from before is the reason.
    static let unproved = "macOS does not say that this chat is kept", without = "this chat is not kept to its folder"
    /// Don't Ask in This Folder where the chat isn't kept to its folder: on a project's page the choice turns that on as well, as
    /// "This folder only, and don't ask" under the field does. In a chat the switch for it is the last item of the same menu.
    @MainActor static func way(_ state: PickerState, _ conversation: ChatSessionController, _ chat: OpenChat?) -> (note: String, off: Bool) {
        if let chat { return (state.unfenceable(chat).map { brief($0, chat.tool) } ?? "Turn on Keep to This Folder below first", true) }
        if Fence.holdsHome(state.path) { return ("This folder holds your home folder", true) }
        let can = Fence.availability(conversation.harness)
        if case .available = can { return ("Turns on Keep to This Folder as well", false) }
        return (brief("", conversation.harness), true)
    }
    /// Why a chat can't be kept to its folder, in one line of a menu. `why` is the whole of it, for a notice.
    static func brief(_ why: String, _ tool: String) -> String {
        if why == PickerState.keptByBlock { return "Block Internet keeps it to its folder already" }
        let name = Harness.named(tool).name
        switch Fence.availability(tool) {
        case .gateway: return "\(name)’s tools run outside this chat"
        case .pending: return "Not available yet for \(name)"
        case .firstStart: return "Start \(name) once without it first"
        case .available: return MenuLines.wide(why) > MenuLines.widest ? "Set it for the project, then begin a new chat" : why
        }
    }
    /// At the mode, while it asks although it is Don't Ask in This Folder.
    static func asks(_ why: String) -> String { "Asks first for now: " + why }
    /// Under Keep to This Folder on the Network page.
    static func page(places: Int, loose: Int) -> String {
        (loose > 0 ? "On, but \(Self.loose(loose))." : "On.") + (places == 0 ? "" : " Kept out of \(places) place\(places == 1 ? "" : "s").")
    }
    static func title(_ strays: [NetStray], folder: String) -> String {
        strays.count == 1 ? "\(ChatMarks.shown(strays[0].name)) is not kept to \(folder)" : "\(strays.count) programs are not kept to \(folder)"
    }
    /// `terminal`: the harness, over its terminal, where it asks and not the app.
    static func text(_ strays: [NetStray], terminal: String? = nil) -> String {
        (strays.count == 1 ? "It has run" : "They have run") + " since before this chat was kept, and can still read and change whatever you can."
            + (terminal.map { silent.contains($0) ? " In this terminal \(Harness.named($0).name) runs commands without asking." : "" } ?? "")
    }
    /// The harnesses whose terminal asks nothing before a command of a kept chat. Pi's has no questions at all; Codex's takes no
    /// policy that asks before each, and its own sandbox, for which it would ask, can't run in the fence.
    static let silent: Set<String> = ["codex", "pi"]
}

/// Over the composer, and over a chat's terminal: the programs from before that Keep to This Folder does not hold, each with
/// Stop, in the rows in which the Network page lists those that Block Internet doesn't. While one runs the lock is off,
/// whether this is put away or not.
struct UnkeptNotice: View {
    let state: PickerState
    let chat: OpenChat
    let strays: [NetStray]
    /// The hub of a check's own.
    var network: NetworkHub?
    /// More of them than this scroll: the notice must not push the conversation away.
    static let most = 3

    var body: some View {
        let hub = network ?? state.network
        ChatBanner(symbol: "lock.open", title: FenceWords.title(strays, folder: chat.name), text: FenceWords.text(strays, terminal: chat.conversation == nil ? chat.tool : nil), tone: .warning,
                   close: { chat.fence?.putAway.formUnion(strays.map(\.id)) }, closeHelp: "Hide this. The lock stays off while one of them runs") {
            EmptyView()
        } detail: {
            let rows = NetStrays(strays: strays, stops: hub.strayStops, framed: false) { hub.stopOutside?(chat.id, $0) }
            // Each name stands under the title, and its Stop under the ×.
            Group { if strays.count <= Self.most { rows } else { ScrollView { rows }.frame(height: 176) } }.padding(.horizontal, -12)
        }
    }
}

/// Keep to This Folder for one chat, at the end of its mode menu. Where it can't be switched it says why.
struct FenceToggle: View {
    let state: PickerState
    let chat: OpenChat
    let on: Bool
    var body: some View {
        let why = state.unfenceable(chat)
        MenuSwitch(title: "Keep to This Folder", note: Self.note(why.map { FenceWords.brief($0, chat.tool) }, on: on, folder: chat.name, loose: state.unkept(chat).count),
                   on: Binding(get: { on }, set: { state.switchFence(chat, on: $0) }), off: why != nil)
    }
    /// `why`: what speaks against switching it.
    static func note(_ why: String?, on: Bool, folder: String, loose: Int = 0) -> String {
        why ?? (on ? loose > 0 ? FenceWords.loose(loose) : "Changes files only in \(folder)" : "Starts the chat again; the conversation stays")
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
                    if chat.conversation?.way?.failed != nil { Button("Edit") { chat.conversation?.changeFailed() } }
                    if stop != .elsewhere { Button("Try Again") { chat.conversation?.startAgain() }.buttonStyle(.borderedProminent) }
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
