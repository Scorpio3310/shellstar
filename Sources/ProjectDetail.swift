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

/// One of Claude Code's settings files sends its chats elsewhere than oMLX: which file, what it sets, and a way to it.
/// Values are never shown, only the names of the variables.
struct ClaudeOverrideRow: View {
    let state: PickerState
    let item: ClaudeOverride
    var body: some View {
        LabeledContent {
            ClaudeOverrideActions(state: state, item: item)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.line).fixedSize(horizontal: false, vertical: true)
                    Text(item.effect(state.engine.name)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .help(ClaudeOverride.why(state.engine.name))
    }
}

/// Show in Finder and Open, for one of Claude Code's settings files.
struct ClaudeOverrideActions: View {
    let state: PickerState
    let item: ClaudeOverride
    var body: some View {
        HStack(spacing: 8) {
            Button("Show in Finder") { state.revealClaudeSettings(item) }
                .help("Shows \(shortened(item.file)) in Finder")
            Button("Open") { state.openClaudeSettings(item) }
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

/// A model's state, memory and speed, with the button that loads or unloads it.
struct ModelStatus: View {
    let state: PickerState
    let model: Model

    var body: some View {
        HStack(spacing: 5) {
            if state.loading(model) {
                ProgressView().controlSize(.mini)
                // The estimate counts down, so the line is drawn again every second.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(state.progress(model, at: context.date)).monospacedDigit()
                }
            } else if state.unloading(model) {
                ProgressView().controlSize(.mini)
                Text("Unloading…")
            } else {
                let facts = Self.facts(state, model)
                Image(systemName: "circle.fill").font(.system(size: 7)).accessibilityHidden(true)
                    .foregroundStyle(model.blocked || facts.first == "Too large" ? .orange
                                     : model.loaded ? .green : Color.secondary)
                // A narrow window leaves out the last facts first: the speed, then the memory.
                ViewThatFits(in: .horizontal) {
                    ForEach((1 ... facts.count).reversed(), id: \.self) { count in
                        Text(facts.prefix(count).joined(separator: " · ")).lineLimit(1)
                    }
                }
                .monospacedDigit()
            }
        }
        .font(.subheadline).foregroundStyle(.secondary)
        .help(Self.help(state, model))
        // One line of text for VoiceOver, also inside the menu's label.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(state.loading(model) || state.unloading(model) ? "Model status changing"
                            : Self.facts(state, model).joined(separator: ", "))
    }

    /// Whether the model is loaded, the context window the harness gets, the memory and the speed.
    static func facts(_ state: PickerState, _ model: Model) -> [String] {
        var facts = state.facts(model)
        let window = model.limit == nil ? "Context unknown" : "\(model.context) context"
        facts.insert(model.note.isEmpty ? window : "\(model.note.capitalized) · \(window)", at: min(1, facts.count))
        return facts
    }

    static func help(_ state: PickerState, _ model: Model) -> String {
        let window = model.limit.map { "Context window of \($0.formatted()) tokens, managed by \(state.engine.name)" }
            ?? "Context window managed by \(state.engine.name)"
        return state.explanation(model) + " · " + window
    }
}

/// Asks before an unload that would stop a reply. The window and the model list each carry one,
/// so that the question appears over whichever of them asked.
struct UnloadConfirmation: ViewModifier {
    let state: PickerState
    let screen: Screen
    /// The question fades out after it has been answered. It keeps its title until then.
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: state.unloadRequest?.id, initial: true) { _, id in if let id { name = id } }
            .alert("Unload \(state.unloadRequest?.id ?? name)?", isPresented: Binding(
                get: { state.unloadRequest != nil && state.screen == screen },
                set: { if !$0 { state.cancelUnload() } }), presenting: state.unloadRequest) { request in
                // The button hands back the request it was shown for: closing the question may reach
                // the window before the button does.
                Button("Unload", role: .destructive) { state.confirmUnload(request) }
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
