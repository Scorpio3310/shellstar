import SwiftUI

// The in-place picker handles quick changes. This sheet keeps search and context
// information available for large catalogs and for first-time launches.
struct ModelBrowser: View {
    @Bindable var state: PickerState
    @FocusState private var field: Bool

    private var selection: Binding<String?> {
        Binding(get: { state.highlightedModel.isEmpty ? nil : state.highlightedModel },
                set: { if let id = $0 { state.highlightedModel = id } })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Choose Model").font(.title2.bold())
                Spacer()
                Text(state.selected?.name ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.padding([.top, .horizontal], 18)
            SheetSearchField(text: $state.modelSearch, prompt: "Search Models")
                .focused($field)
                .onChange(of: state.modelSearching) { _, value in field = value }
                .onChange(of: field) { _, value in state.modelSearching = value }
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            ScrollViewReader { proxy in
                List(state.options, selection: selection) { model in
                    HStack(spacing: 10) {
                        Image(systemName: state.chosen?.id == model.id ? "checkmark.circle.fill" : "cpu")
                            .accessibilityLabel("Current model").accessibilityHidden(state.chosen?.id != model.id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.id).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            Text([model.availability, model.note].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(model.context).monospacedDigit()
                    }
                    .padding(.vertical, 4)
                    .tag(model.id)
                    .selectionDisabled(model.blocked)
                    .disabled(model.blocked)
                    .help(model.blocked ? model.reason : model.id)
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                    if let id = ids.first { state.pickModel(id) }
                }
                .task(id: state.highlightedModel) {
                    // AppKit must finish updating the list before a scroll request.
                    await Task.yield()
                    guard !Task.isCancelled, !state.highlightedModel.isEmpty else { return }
                    proxy.scrollTo(state.highlightedModel)
                }
                .overlay {
                    if state.options.isEmpty {
                        ContentUnavailableView(state.modelSearch.isEmpty ? state.catalog.message : "No Matching Models",
                                               systemImage: "cpu")
                    }
                }
            }
            Divider()
            TierIssue(text: state.catalog.issue).padding([.top, .horizontal], 16)
            if !state.notice.isEmpty { Feedback(state: state).padding(.top, 12) }
            HStack {
                Spacer()
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                Button(state.pendingLaunch ? "Launch" : "Use Model") {
                    state.pickModel(state.highlightedModel)
                }.keyboardShortcut(.defaultAction)
                    .disabled(!state.options.contains { $0.id == state.highlightedModel && !$0.blocked })
            }.padding(16)
        }
        .frame(width: 520, height: 384)
    }
}

// A sheet doesn't necessarily have a toolbar. Embed the AppKit control directly.
struct SheetSearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String

    @MainActor final class Coordinator: NSObject {
        let text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        @objc func changed(_ field: NSSearchField) { text.wrappedValue = field.stringValue }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.controlSize = .large
        field.sendsSearchStringImmediately = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
    }
}
