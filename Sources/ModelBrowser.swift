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

    private var highlighted: Model? { state.options.first { $0.id == state.highlightedModel } }

    /// Where the model is, what limits it and how fast it has been.
    private func caption(_ model: Model) -> String {
        let place = state.loading(model) ? "Loading…" : state.unloading(model) ? "Unloading…"
            : !model.loaded && !state.catalog.fits(model) ? "Too large" : model.availability
        return [place, model.slowness, model.note, state.speed(model)?.text ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                // It is there to look after the models as well. Only a launch waits for the choice.
                Text(state.pendingLaunch ? "Choose Model" : "Models").font(.title2.bold())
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
                        Image(systemName: state.chosen?.id == model.id ? "checkmark.circle.fill" : "cube")
                            .accessibilityLabel("Current model").accessibilityHidden(state.chosen?.id != model.id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.id).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            Text(caption(model)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(model.context)
                            if let bytes = model.memory {
                                Text(Catalog.bytes(bytes)).font(.callout)
                                    .foregroundStyle(model.loaded || state.catalog.fits(model) ? Color.secondary : ChatInk.warning)
                            }
                        }
                        .monospacedDigit()
                    }
                    .padding(.vertical, 4)
                    .tag(model.id)
                    .selectionDisabled(model.blocked)
                    .disabled(model.blocked)
                    .help(model.blocked ? model.reason : model.id + " · " + state.explanation(model))
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self) { ids in
                    if let model = state.options.first(where: { ids.contains($0.id) }), state.loadable(model) {
                        Button(model.loaded ? "Unload Model" : "Load Model") { state.toggleLoaded(model.id) }
                            .disabled(!state.canChange(model))
                    }
                } primaryAction: { ids in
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
                                               systemImage: "cube")
                    }
                }
            }
            Divider()
            TierIssue(text: state.catalog.need).padding([.top, .horizontal], 16)
            if !state.notice.isEmpty { Feedback(state: state).padding(.top, 12) }
            HStack {
                if let model = highlighted, state.loadable(model) {
                    Button(model.loaded ? "Unload" : "Load") { state.toggleLoaded(model.id) }
                        .disabled(!state.canChange(model))
                        .help(state.hint(model))
                }
                if let ceiling = state.catalog.ceiling {
                    Text("\(Catalog.share(state.catalog.taken, of: ceiling)) in use")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .help("The memory \(state.engine.name)'s loaded models take, and the most it allows them")
                } else if state.catalog.taken > 0 {
                    Text("\(Catalog.bytes(state.catalog.taken)) in use")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .help("The memory \(state.engine.name)'s loaded models take together")
                }
                Spacer()
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                Button(state.pendingLaunch ? "Launch" : "Use Model") {
                    state.pickModel(state.highlightedModel)
                }.keyboardShortcut(.defaultAction)
                    .disabled(!state.options.contains { $0.id == state.highlightedModel && !$0.blocked })
            }.padding(16)
        }
        .frame(width: 520, height: 384)
        .modifier(UnloadConfirmation(state: state, screen: .models))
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
