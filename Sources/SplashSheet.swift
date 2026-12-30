import SwiftUI

/// The models that Splash suggests for this Mac, each with its size and a Download beside it: the click is the yes.
struct SplashModelsSheet: View {
    let state: PickerState
    let close: () -> Void
    /// This Mac's memory in GB. The pictures hand in another.
    var memory = SplashSuggestion.memory
    /// What is on this Mac already.
    @State var here: Set<String> = []
    @State var free: Int?

    private var desk: SplashDesk { state.splashDesk }
    static let width: CGFloat = 560

    struct Line: Equatable, Identifiable {
        var id: String
        var name: String
        var about: String
        /// In bytes. Nil where nobody says it.
        var size: Int?
        var draftFor: String?
        var here = false
    }
    /// The drafts that a start lacked come first, then Splash's suggestions, then what was begun and isn't among them.
    static func lines(_ desk: SplashDesk, memory: Int, here: Set<String>) -> [Line] {
        var lines = desk.missing.sorted { $0.key < $1.key }.map { Line(id: $0.key, name: "Draft for " + $0.value.model, about: "The small second model that Splash writes it with", size: $0.value.size, draftFor: $0.value.model) }
        lines += desk.suggestions(memory: memory).map { Line(id: $0.id, name: $0.name, about: $0.about, size: $0.size * 1_000_000_000, here: here.contains($0.id)) }
        lines += desk.loads.sorted { $0.key < $1.key }.filter { load in !lines.contains { $0.id == load.key } }
            .map { Line(id: $0.key, name: $0.key, about: "", size: $0.value.expected > 0 ? $0.value.expected : nil, draftFor: $0.value.draftFor) }
        return lines
    }

    var body: some View {
        let lines = Self.lines(desk, memory: memory, here: here)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Get a Model for Splash").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("What Splash suggests for a Mac with \(memory) GB of memory. Downloads come from Hugging Face." + (free.map { " \(SplashDesk.size($0)) is free on this Mac." } ?? ""))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
            Divider()
            if lines.isEmpty {
                Text("Splash suggests no model for a Mac with \(memory) GB of memory.").font(.system(size: 13)).foregroundStyle(.secondary).padding(20)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(lines) { line in
                            if line.id != lines.first?.id { Divider().padding(.leading, 20) }
                            row(line)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 480).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text("A download goes on while this sheet is closed.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 13)
        }
        .frame(width: Self.width)
        .task(id: desk.loads.count) { await look() }
    }

    private func look() async {
        free = desk.free()
        here.formUnion(await SplashShelf.shared.models(desk.site).map(\.id))
    }

    private func row(_ line: Line) -> some View {
        let load = desk.loads[line.id], short = line.size.flatMap { size in free.map { size > $0 } } ?? false
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if !line.about.isEmpty { Text(line.about).font(.system(size: 12)).foregroundStyle(.secondary) }
                if line.name != line.id { Text(line.id).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                if let load {
                    if load.runs { ProgressView(value: load.share ?? 0).progressViewStyle(.linear).controlSize(.small).frame(maxWidth: 300).padding(.top, 2).accessibilityHidden(true) }
                    Text(load.words).font(.system(size: 11.5)).monospacedDigit().foregroundStyle({ if case .failed = load.phase { true } else { false } }() ? AnyShapeStyle(ChatInk.warning) : AnyShapeStyle(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                } else if short, !line.here {
                    Text("Not enough room on this Mac’s disk").font(.system(size: 11.5)).foregroundStyle(ChatInk.warning)
                }
            }
            Spacer(minLength: 8)
            if let size = line.size { Text((line.draftFor == nil ? "" : "about ") + SplashDesk.size(size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
            Group {
                if line.here, load == nil {
                    Text("On this Mac").font(.system(size: 12)).foregroundStyle(.secondary)
                } else if load?.runs == true {
                    Button("Cancel") { desk.cancel(line.id) }.help("Stops the download. What has come stays, and it can go on")
                } else {
                    Button(load == nil ? "Download" : "Go On") { desk.get(line.id, size: line.size ?? 0, draftFor: line.draftFor) }.disabled(short && load == nil)
                        .accessibilityLabel((load == nil ? "Download " : "Go on with ") + line.name + (line.size.map { ", " + SplashDesk.size($0) } ?? ""))
                }
            }
            .controlSize(.small).frame(minWidth: 84, alignment: .trailing)
        }
        .padding(.horizontal, 20).padding(.vertical, 9)
    }
}

/// The sheet, and the question before a model is deleted, over the window that asked for them.
struct SplashModelsDoor: ViewModifier {
    let state: PickerState
    let asker: Asker
    @State private var name = ""

    func body(content: Content) -> some View {
        let desk = state.splashDesk
        content
            .sheet(isPresented: Binding(get: { desk.shown == asker }, set: { if !$0, desk.shown == asker { desk.shown = nil } })) { SplashModelsSheet(state: state) { desk.shown = nil } }
            .onChange(of: desk.deleting?.model.id, initial: true) { _, id in if let id { name = id } }
            .alert("Delete \(desk.deleting?.model.id ?? name)?", isPresented: Binding(get: { desk.deleting?.asker == asker }, set: { if !$0 { desk.keepIt() } }), presenting: desk.deleting?.model) { model in
                // The model it was shown for: closing the question may reach the desk before the button does.
                Button("Delete", role: .destructive) { state.confirmSplashDelete(model, asker) }
                Button("Cancel", role: .cancel) { desk.keepIt() }
            } message: { Text(SplashDesk.question($0)) }
            .alert("\(desk.narrow.map { Catalog.size($0.asked) } ?? "It") is too much context for \(desk.narrow?.model ?? "this model")", isPresented: Binding(get: { desk.narrow?.asker == asker }, set: { if !$0 { desk.narrow = nil } }), presenting: desk.narrow) { narrow in
                if let fits = narrow.fits { Button("Use \(Catalog.size(fits))") { Asker.$now.withValue(asker) { state.choose(context: fits, for: narrow.model, starts: true) } } }
                Button("Automatic") { Asker.$now.withValue(asker) { state.choose(context: nil, for: narrow.model, starts: true) } }
                Button("Cancel", role: .cancel) { state.declineSplash(narrow.model) }
            } message: { Text(($0.fits.map { "With the memory there is Splash can give it \(Catalog.size($0)) at the most." } ?? "There isn’t enough memory for it now.") + " Automatic gives it what fits.") }
            .alert("Get the draft of \(desk.wanting?.model ?? "this model")?", isPresented: Binding(get: { desk.wanting?.asker == asker }, set: { if !$0 { desk.wanting = nil } }), presenting: desk.wanting) { wanting in
                Button("Download") { desk.fetch(wanting) }
                Button("Cancel", role: .cancel) { state.declineSplash(wanting.model) }
            } message: { Text($0.words) }
            .alert(desk.lacking?.title ?? "Not enough free memory", isPresented: Binding(get: { desk.lacking?.asker == asker }, set: { if !$0 { desk.lacking = nil } }), presenting: desk.lacking) { lacking in
                Button(lacking.held.count == 1 ? "Unload \(lacking.held[0].model)" : "Unload \(lacking.held.count) Models") { Asker.$now.withValue(asker) { state.makeRoom(lacking) } }
                if lacking.room != nil { Button("Start Anyway") { Asker.$now.withValue(asker) { state.startAnyway(lacking) } } }
                Button("Cancel", role: .cancel) { state.declineSplash(lacking.model) }
            } message: { Text($0.words) }
    }
}
