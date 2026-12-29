import SwiftUI

// The in-place picker handles quick changes. This sheet keeps search and context
// information available for large catalogs and for first-time launches.
struct ModelBrowser: View {
    @Bindable var state: PickerState
    /// Over the First Steps, for the chats without a project, with a search and a chosen row of its own. Nil over the main window.
    var browser: FirstBrowser?
    @FocusState private var field: Bool

    /// The models with these words in their name.
    static func found(_ words: String, in catalog: Catalog) -> [Model] {
        let query = words.trimmingCharacters(in: .whitespaces)
        return catalog.models.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) || $0.alias.localizedCaseInsensitiveContains(query) }
    }

    private var place: ChoicePlace { browser == nil ? state.page : state.steps }
    private var highlighted: String { browser?.highlighted ?? state.highlightedModel }
    private func highlight(_ id: String) { if let browser { browser.highlighted = id } else { state.highlightedModel = id } }
    private var selection: Binding<String?> {
        Binding(get: { highlighted.isEmpty ? nil : highlighted }, set: { if let id = $0 { highlight(id) } })
    }
    private var search: Binding<String> {
        Binding(get: { browser?.search ?? state.modelSearch }, set: { words in
            guard let browser else { return state.modelSearch = words }
            guard words != browser.search else { return }
            browser.search = words
            browser.highlighted = Self.found(words, in: place.catalog).first { !$0.blocked }?.id ?? ""
        })
    }
    private var searching: Bool { browser?.searching ?? state.modelSearching }
    private func use(_ id: String) { if browser == nil { state.pickModel(id) } else { state.takeFromBrowser(id) } }
    private func toggle(_ model: Model) { place.asks { state.toggleLoaded(model.id, on: place.engine, for: place.tool) } }

    /// Where the model is, what limits it and how fast it has been.
    private func caption(_ model: Model, _ engine: any Engine, _ catalog: Catalog) -> String {
        let word = state.loading(model, on: engine) ? "Loading…" : state.unloading(model, on: engine) ? "Unloading…"
            : !model.loaded && !catalog.fits(model) ? "Too large" : model.availability
        return [word, model.slowness, model.note, place.shared ? state.speed(model)?.text ?? "" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        let place = place, engine = place.engine, catalog = place.catalog, options = Self.found(search.wrappedValue, in: catalog), chosen = place.chosen?.id, launches = browser == nil && state.pendingLaunch
        VStack(spacing: 0) {
            HStack {
                // It is there to look after the models as well. Only a launch waits for the choice.
                Text(launches ? "Choose Model" : "Models").font(.title2.bold())
                Spacer()
                Text(browser == nil ? state.selected?.name ?? "" : Project(path: place.folder).name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.padding([.top, .horizontal], 18)
            SheetSearchField(text: search, prompt: "Search Models")
                .focused($field)
                .onChange(of: searching) { _, value in field = value }
                .onChange(of: field) { _, value in if let browser { browser.searching = value } else { state.modelSearching = value } }
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            ScrollViewReader { proxy in
                List(options, selection: selection) { model in
                    HStack(spacing: 10) {
                        Image(systemName: chosen == model.id ? "checkmark.circle.fill" : "cube")
                            .accessibilityLabel("Current model").accessibilityHidden(chosen != model.id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.id).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            Text(caption(model, engine, catalog)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(model.context)
                            if let bytes = model.memory {
                                Text(Catalog.bytes(bytes)).font(.callout)
                                    .foregroundStyle(model.loaded || catalog.fits(model) ? Color.secondary : ChatInk.warning)
                            }
                        }
                        .monospacedDigit()
                    }
                    .padding(.vertical, 4)
                    .tag(model.id)
                    .selectionDisabled(model.blocked)
                    .disabled(model.blocked)
                    .help(model.blocked ? model.reason : model.id + " · " + state.explanation(model, on: engine, in: catalog))
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self) { ids in
                    if let model = options.first(where: { ids.contains($0.id) }), state.loadable(model, on: engine) {
                        Button(model.loaded ? "Unload Model" : "Load Model") { toggle(model) }
                            .disabled(!state.canChange(model, on: engine, in: catalog))
                    }
                } primaryAction: { ids in
                    if let id = ids.first { use(id) }
                }
                .task(id: highlighted) {
                    // AppKit must finish updating the list before a scroll request.
                    await Task.yield()
                    guard !Task.isCancelled, !highlighted.isEmpty else { return }
                    proxy.scrollTo(highlighted)
                }
                .overlay {
                    if options.isEmpty {
                        ContentUnavailableView(search.wrappedValue.isEmpty ? catalog.message : "No Matching Models",
                                               systemImage: "cube")
                    }
                }
            }
            Divider()
            TierIssue(text: catalog.need).padding([.top, .horizontal], 16)
            if browser == nil { if !state.notice.isEmpty { Feedback(state: state).padding(.top, 12) } }
            else if !place.notice.isEmpty { Label(place.notice, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary).lineLimit(3).padding([.top, .horizontal], 12) }
            HStack {
                if let model = options.first(where: { $0.id == highlighted }), state.loadable(model, on: engine) {
                    Button(model.loaded ? "Unload" : "Load") { toggle(model) }
                        .disabled(!state.canChange(model, on: engine, in: catalog))
                        .help(state.hint(model, on: engine, in: catalog))
                }
                if let ceiling = catalog.ceiling {
                    Text("\(Catalog.share(catalog.taken, of: ceiling)) in use")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .help("The memory \(engine.name)'s loaded models take, and the most it allows them")
                } else if catalog.taken > 0 {
                    Text("\(Catalog.bytes(catalog.taken)) in use")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .help("The memory \(engine.name)'s loaded models take together")
                }
                Spacer()
                Button("Cancel") { if browser == nil { state.show(.projects) } else { state.firstSteps.browser = nil } }.keyboardShortcut(.cancelAction)
                Button(launches ? "Launch" : "Use Model") {
                    use(highlighted)
                }.keyboardShortcut(.defaultAction)
                    .disabled(!options.contains { $0.id == highlighted && !$0.blocked })
            }.padding(16)
        }
        .frame(width: 520, height: 384)
        .modifier(UnloadConfirmation(state: state, screen: .models, asker: place.asker))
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
