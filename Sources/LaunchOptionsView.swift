import SwiftUI

/// Where a project's extra arguments are typed. The sheet shows the command line they lead to, so
/// that nobody has to guess which word goes to oMLX and which to the harness.
struct LaunchOptionsSheet: View {
    @Bindable var state: PickerState
    @FocusState private var field: Bool

    /// What the line could say, for the harness it is for.
    static func example(_ harness: Harness) -> String {
        switch harness.id {
        case "claude": "--permission-mode plan"
        case "openclaw": "--tools-profile minimal"
        default: "Arguments for \(harness.name)"
        }
    }
    /// Which words oMLX keeps for itself with this harness.
    static func note(_ harness: Harness) -> String {
        let own = LaunchOptions.own(harness.id)
        let names = (own.switches.sorted() + own.valued.sorted())
        let passed = "Every word goes to \(harness.name) as it is"
        guard let last = names.last else { return passed + "." }
        let list = names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
        return passed + ", except oMLX's own \(list)."
    }

    /// A sentence whose option names stay whole when it wraps: a line would otherwise break after a
    /// hyphen and leave `--` at its end. A word joiner after each hyphen forbids that and shows nothing.
    static func whole(_ sentence: String) -> String {
        sentence.replacingOccurrences(of: "-", with: "-\u{2060}")
    }

    var body: some View {
        let harness = state.harness
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Launch Options").font(.title2.bold())
                Spacer()
                Text([state.selected?.name ?? "", harness.name].filter { !$0.isEmpty }.joined(separator: " · "))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: 10) {
                TextField("Launch Options", text: $state.optionsDraft, prompt: Text(Self.example(harness)))
                    .labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced())
                    .autocorrectionDisabled()
                    .focused($field)
                    .onSubmit { state.saveOptions() }
                    .accessibilityLabel("Launch options for \(harness.name)")
                Text(Self.whole("Added each time \(harness.name) starts \(LooseChats.is(state.path) ? "without a project" : "in this project"), in the window and in the Terminal menu. "
                                + Self.note(harness) + " Quotes group words, and nothing is expanded but a leading ~."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let fault = state.optionsFault {
                    Label(Self.whole(fault), systemImage: "exclamationmark.triangle")
                        .accessibilityLabel(fault)
                        .font(.callout).foregroundStyle(ChatInk.warning).fixedSize(horizontal: false, vertical: true)
                } else if let preview = state.optionsPreview {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("A new chat starts as").font(.callout).foregroundStyle(.secondary)
                        Text(preview).font(.callout.monospaced()).textSelection(.enabled)
                            .lineLimit(4).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Command line: \(preview)")
                    }
                    if let advice = state.optionsAdvice {
                        Label(Self.whole(advice), systemImage: "info.circle")
                            .accessibilityLabel(advice)
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            if !state.notice.isEmpty { Feedback(state: state).padding(.top, 12) }
            HStack {
                Button("Clear") { state.optionsDraft = "" }
                    .disabled(state.optionsDraft.isEmpty)
                    .help("Start \(harness.name) in this project as oMLX starts it")
                Spacer()
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                Button("Save") { state.saveOptions() }.keyboardShortcut(.defaultAction)
                    .disabled(state.optionsFault != nil)
            }.padding(16)
        }
        .frame(width: 540)
        .onAppear { field = true }
    }
}
