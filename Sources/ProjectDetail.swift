import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Feedback: View {
    let state: PickerState
    /// Why the chat in front did not do what was asked of it (`ChatSessionController.refusal`), under a chat.
    var refusal: String?
    var body: some View {
        if !state.notice.isEmpty { line(state.notice, undo: state.offersUndo) }
        if let refusal, refusal != state.notice { line(refusal) }
    }
    private func line(_ words: String, undo: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle").accessibilityHidden(true)
            // oMLX explains a refused load at some length. The tooltip has what does not fit.
            Text(words).lineLimit(3).help(words)
            if undo {
                Button("Undo") { state.undo() }.buttonStyle(.link)
            }
        }
        .font(.callout).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Show in Finder and Open, for one of Claude Code's settings files.
struct ClaudeOverrideActions: View {
    let state: PickerState
    let item: ClaudeOverride
    /// The window it is in, where it is said when the file has gone.
    var asker = Asker.main
    var body: some View {
        HStack(spacing: 8) {
            Button("Show in Finder") { Asker.$now.withValue(asker) { state.revealClaudeSettings(item) } }
                .help("Shows \(shortened(item.file)) in Finder")
            Button("Open") { Asker.$now.withValue(asker) { state.openClaudeSettings(item) } }
                .help("Opens \(shortened(item.file)) in the app that opens JSON files")
        }
        .fixedSize()
    }
}

/// One tier model that is too small blocks every model. Say so wherever a model is chosen.
struct TierIssue: View {
    let text: String
    var body: some View {
        if !text.isEmpty {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Asks before an unload that would stop a reply. The window and the model list each carry one,
/// so that the question appears over whichever of them asked.
struct UnloadConfirmation: ViewModifier {
    let state: PickerState
    let screen: Screen
    /// The window it hangs on: the main one, or the First Steps, whose list of all models is a sheet of their own.
    var asker = Asker.main
    private var asks: Bool {
        guard let request = state.unloadRequest, request.asker == asker else { return false }
        return screen == (asker == .steps ? state.firstSteps.browser == nil ? .projects : .models : state.screen)
    }
    /// The question fades out after it has been answered. It keeps its title until then.
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: state.unloadRequest?.title, initial: true) { _, title in if let title { name = title } }
            .alert(state.unloadRequest?.title ?? name, isPresented: Binding(
                get: { asks },
                set: { if !$0 { state.cancelUnload() } }), presenting: state.unloadRequest) { request in
                // The button hands back the request it was shown for: closing the question may reach
                // the window before the button does.
                Button(request.act, role: .destructive) { Asker.$now.withValue(asker) { state.confirmUnload(request) } }
                Button("Cancel", role: .cancel) { state.cancelUnload() }
            } message: { request in
                Text(request.message)
            }
    }
}

/// The harnesses the engine cannot set up, at the end of a menu of harnesses: named as not available, and not to be
/// chosen. Where macOS draws a disabled item in a menu as if it could be chosen, choosing one says why it cannot.
struct HarnessesUnavailable: View {
    let state: PickerState
    let except: String
    var body: some View {
        let none = state.harnesses.filter { !$0.unavailable.isEmpty && $0.id != except }
        if !none.isEmpty {
            Divider()
            Section("Not Available on \(state.engine.name)") {
                ForEach(none) { harness in
                    Button(harness.menuTitle) { state.notice = harness.unavailable }.disabled(true)
                }
            }
        }
    }
}
