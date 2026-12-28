import SwiftUI

/// A model for a Mac that has none: one for each size of Mac, by its memory. The table is a part of the app and has the month in which
/// somebody last looked. Nobody is asked for it, and nothing is downloaded from here: Get It… says how the engine gets the model, and the
/// person starts that there. It stands only where a sentence says that there is no model, and never once one was chosen in this app.
struct FirstModel: Equatable {
    struct Build: Equatable {
        /// What the engine calls it, and its size in GB.
        let name: String, size: Double
        /// Ollama has several builds under one name and gives a Mac its own. This tag names that one alone, for `Tests/first-model.sh`.
        let mac: String
        init(_ name: String, _ size: Double, mac: String = "") { (self.name, self.size, self.mac) = (name, size, mac) }
    }
    /// The Macs it is for, by their memory in GB.
    let macs: Range<Int>
    let name, maker, licence: String
    let omlx, ollama: Build
    /// What the cache takes with 64K of context, and what macOS gives the graphics processor on the smallest of these Macs, both in GB.
    let cache, given: Double
    /// What the person should know of it before the download. Empty where there is nothing.
    let note: String
    /// Whether an M chip without Pro, Max or Ultra writes slowly with it.
    let heavy: Bool

    init(_ macs: Range<Int>, _ name: String, by maker: String, _ licence: String = "Apache 2.0", omlx: Build, ollama: Build,
         cache: Double, given: Double, note: String = "", heavy: Bool = false) {
        (self.macs, self.name, self.maker, self.licence, self.omlx, self.ollama) = (macs, name, maker, licence, omlx, ollama)
        (self.cache, self.given, self.note, self.heavy) = (cache, given, note, heavy)
    }

    /// The month in which somebody last held every row against the four rules. Changed by hand alone, by whoever has looked.
    static let month = (year: 2026, month: 12)
    /// A row is one line, to be changed or taken out as one, from the least memory to the most. A Mac gets the last row that is for it, and
    /// where none is, the sentence it had without a table (`Catalog.need`).
    /// A row needs a licence of Apache 2.0 or MIT and no sign-in; a place in Ollama's own library and a build for oMLX by oMLX's maker or
    /// by mlx-community; room for 64K of context on its smallest Mac; and published results and people's reports, of the last months, of
    /// it at work in a harness. That this build was run in the Harness Benchmark here is no condition: only Qwen3.8-27B's was.
    static let table: [FirstModel] = [
        FirstModel(16 ..< 32, "Gemma 4 12B", by: "Google", omlx: Build("Jundot/gemma-4-12B-it-oQ4e-mtp", 8.1), ollama: Build("gemma4:12b", 7.7, mac: "12b-mlx"), cache: 1.4, given: 12.7, note: "for small, clear tasks"),
        FirstModel(32 ..< .max, "Qwen3.8-27B", by: "Alibaba", omlx: Build("Jundot/Qwen3.8-27B-oQ4e-mtp", 17.5), ollama: Build("qwen3.8:27b", 19.4, mac: "27b-mlx"), cache: 4.3, given: 26.8, heavy: true),
        // Waits: with this very build long turns of Claude Code on oMLX lost the tool call (oMLX #5927, open on 28 December 2026). Once that is closed, this one line:
        // FirstModel(64 ..< .max, "Qwen4-35B-A3B", by: "Alibaba", omlx: Build("mlx-community/Qwen4-35B-A3B-oQ4e-mtp", 35.2), ollama: Build("qwen4:35b-a3b", 36.7, mac: "35b-a3b-dflash2-nvfp4"), cache: 1.3, given: 51),
    ]
    /// Below this many GB nothing that does well in a harness fits.
    static let least = 16

    /// The table holds for half a year after its month. Then the app says what it says without one: silent rather than wrong.
    static func holds(_ now: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Bool {
        calendar.date(from: DateComponents(year: month.year, month: month.month + 7, day: 1)).map { now < $0 } ?? false
    }
    static var dated: String {
        ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][month.month - 1] + " \(month.year)"
    }
    /// "M4" for "Apple M4": a chip whose memory is too slow for a heavy model. Nil for a Pro, Max or Ultra, and for a name it can't read.
    static func plain(_ chip: String) -> String? {
        guard chip.hasPrefix("Apple M") else { return nil }
        let name = chip.dropFirst(6)
        return name.count > 1 && name.dropFirst().allSatisfy { $0.isASCII && $0.isNumber } ? String(name) : nil
    }

    /// What is said on one Mac and one engine, on the welcome page, on a project's page and by Get It….
    struct Said: Equatable {
        /// Nil where the Mac has too little memory for any.
        let model: FirstModel?
        let memory: Int
        let engine: EngineKind
        /// The chip, where the model is slow on it.
        var slow: String?
        /// oMLX's app, and where Ollama's program is. Looked for when the person wants the model.
        var app: URL?
        var program: String?
    }
    /// Nil where nothing is suggested: on a custom endpoint, on a Mac of a size that has no row, and once the table is too old.
    static func said(memory: Int, chip: String, engine: EngineKind, now: Date, table: [FirstModel] = table) -> Said? {
        guard engine != .endpoint, memory > 0, holds(now) else { return nil }
        if memory < least { return Said(model: nil, memory: memory, engine: engine) }
        return table.last { $0.macs.contains(memory) }.map { Said(model: $0, memory: memory, engine: engine, slow: $0.heavy ? plain(chip) : nil) }
    }
    /// Whether an engine has a model on this Mac, as its list says. One that doesn't answer doesn't count, and one that wants another key
    /// may well have one. Nil while it starts: it can't say yet.
    static func has(_ list: Catalog) -> Bool? {
        switch list.state {
        case .ready: list.models.contains { !$0.cloud }
        case .auth: true
        case .loading, .checking: nil
        case .empty, .offline, .timeout, .invalid, .localOnly: false
        }
    }
    /// Today's sentence in two lines, as a suggestion has them: that there is no model, and what to do about it.
    static func lines(_ need: String) -> (first: String, second: String) {
        guard let end = need.range(of: ". ") else { return (need, "") }
        return (String(need[..<end.lowerBound]) + ".", String(need[end.upperBound...]))
    }
}

extension FirstModel.Said {
    /// oMLX downloads one build, whose size is known. What Ollama has under a name moves, so its size is about right.
    private var build: FirstModel.Build? { engine == .ollama ? model?.ollama : model?.omlx }
    private var size: String { build.map { engine == .ollama ? "about \(Int($0.size.rounded())) GB" : String(format: "%.1f GB", $0.size) } ?? "" }
    private var facts: [String] {
        [size + " from " + (engine == .ollama ? "ollama.com" : "Hugging Face"), model?.note ?? "", slow.map { "slow on an \($0)" } ?? "", "suggested in \(FirstModel.dated)"].filter { !$0.isEmpty }
    }
    var title: String {
        model.map { "\($0.name) by \($0.maker) fits this Mac's \(memory) GB." } ?? "\(memory) GB of memory is too little for a model that does well in a harness."
    }
    var detail: String {
        guard model != nil else { return "As of \(FirstModel.dated). For a model on another computer, choose Custom Endpoint." }
        let line = facts.joined(separator: " · ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }
    /// The same in one sentence, for the line under a project's field.
    var sentence: String { model == nil ? title : String(title.dropLast()) + ": " + facts.joined(separator: ", ") + "." }
    var symbol: String { model == nil ? "info.circle" : "arrow.down.circle" }
    /// What VoiceOver calls the button.
    var spoken: String { "Get \(model?.name ?? "")" }

    var heading: String { "Get \(model?.name ?? "") with \(engine.name)" }
    /// What the first button copies: the name for oMLX's field, or the line for Terminal, whole. Terminal doesn't find a program that only
    /// Ollama's app has, so that one is named by its place.
    var copied: String {
        guard let build else { return "" }
        guard engine == .ollama else { return build.name }
        let inside = program.flatMap { $0.contains(".app/") ? $0 : nil }
        return (inside.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" } ?? "ollama") + " pull " + build.name
    }
    var words: String {
        guard let model, let build else { return "" }
        let how = engine == .ollama
            ? "Run this in Terminal. Ollama downloads \(size) from ollama.com and shows how far it is. Once it is there, this page shows it."
            : "In oMLX choose Downloads, paste this name under Add Model from Hugging Face and press Download. oMLX then downloads \(size) from huggingface.co. Once it is there, this page shows it."
        let by = engine == .ollama ? "" : build.name.hasPrefix("Jundot/") ? " This build is by oMLX's maker." : " This build is by \(build.name.prefix { $0 != "/" }), on Hugging Face."
        return "\(how)\n\n\(copied)\n\nThe model is \(model.maker)'s, free to use under the \(model.licence) licence.\(by)"
    }
    var take: String { engine == .ollama ? "Copy Command" : app == nil ? "Copy Name" : "Copy Name and Open oMLX" }
    /// The page of exactly this build.
    var page: URL? { build.flatMap { URL(string: engine == .ollama ? "https://ollama.com/library/\($0.name)" : "https://huggingface.co/\($0.name)") } }
}

/// What the window knows of a first model, and what Get It… is about.
@MainActor @Observable
final class FirstModelDesk {
    /// The engine, by its identity, that a model may be suggested for: it lists none, this Mac's other one has none either, and none was
    /// ever chosen in this app.
    fileprivate(set) var bare: String?
    /// What the alert says.
    var asked: FirstModel.Said?
    /// Whether an engine has a model on this Mac, as it last said, by its identity. The other one of the two is asked once.
    @ObservationIgnored fileprivate var found: [String: Bool] = [:]
    @ObservationIgnored fileprivate var asking: Set<String> = []
    /// Which Mac this is and what day. `SHELLSTAR_MEMORY_GB` and `SHELLSTAR_CHIP` name another Mac, for the checks.
    @ObservationIgnored var memory = env["SHELLSTAR_MEMORY_GB"].flatMap { Int($0) } ?? Int(ProcessInfo.processInfo.physicalMemory >> 30)
    @ObservationIgnored lazy var chip = env["SHELLSTAR_CHIP"] ?? BenchMac.current().chip
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored var table = FirstModel.table
    /// What a click does outside this window. The checks hand in their own.
    @ObservationIgnored var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored var start: (URL) -> Void = { NSWorkspace.shared.openApplication(at: $0, configuration: NSWorkspace.OpenConfiguration()) }
    @ObservationIgnored var board = NSPasteboard.general

    fileprivate func set(_ engine: String?) { if bare != engine { bare = engine } }
}

extension PickerState {
    /// What is said of a first model while there is none. Nil where today's words stand.
    var firstModel: FirstModel.Said? {
        guard catalog.state == .empty, catalog.issue.isEmpty, firstModels.bare == engine.identity else { return nil }
        return FirstModel.said(memory: firstModels.memory, chip: firstModels.chip, engine: engine.kind, now: firstModels.now(), table: firstModels.table)
    }
    /// With each answer of the window's engine: whether a first model may be suggested. The other of the two engines on this Mac is asked for
    /// its list once, and until it has answered nothing is suggested.
    func weighFirstModel() {
        let desk = firstModels
        // One that has stopped since still has what it listed.
        if [.ready, .empty, .auth].contains(catalog.state) { desk.found[engine.identity] = FirstModel.has(catalog) }
        guard catalog.state == .empty, engine.kind != .endpoint, !store.hadModel else { return desk.set(nil) }
        let other = engines(engine.kind == .omlx ? .ollama : .omlx, store), id = other.identity
        // The model's panel may have looked at it since.
        if desk.found[id] == true || lists[id].flatMap(FirstModel.has) == true { return desk.set(nil) }
        if desk.found[id] == false { return desk.set(engine.identity) }
        desk.set(nil)
        guard desk.asking.insert(id).inserted else { return }
        Task {
            let there = other.kind == .ollama ? await services.ollama(other) : services.present(other)
            if there { await list(other, for: tool) }
            desk.asking.remove(id)
            // One that starts just now can't say yet, and is asked again with the next answer of the window's own.
            guard let has = there ? lists[id].flatMap(FirstModel.has) : false else { return }
            desk.found[id] = has
            weighFirstModel()
        }
    }
    /// Get It…: how the engine gets the model.
    func getFirstModel() {
        guard var said = firstModel, said.model != nil else { return }
        said.app = ModelSource.app(engine)
        said.program = engine.kind == .ollama ? OllamaEngine.program() : nil
        firstModels.asked = said
    }
    /// The first button of the alert: what the engine needs is on the clipboard, and oMLX in front. The download begins there.
    func copyFirstModel(_ said: FirstModel.Said) {
        firstModels.board.clearContents()
        firstModels.board.setString(said.copied, forType: .string)
        if let app = said.app { firstModels.start(app) }
    }
}

extension String {
    /// As it is drawn: a line never ends between a number and its GB.
    var keptGB: String { replacingOccurrences(of: " GB", with: "\u{A0}GB") }
}

/// The row under Models on the welcome page: one model that fits this Mac, or that none does.
struct FirstModelRow: View {
    let state: PickerState
    let said: FirstModel.Said

    var body: some View {
        LabeledContent {
            if said.model != nil {
                Button("Get It…") { state.getFirstModel() }
                    .fixedSize().accessibilityLabel(said.spoken)
                    .help("Says how \(state.engine.name) gets it. Nothing is downloaded before you start it there.")
            }
        } label: {
            GetStarted.titled(said.title.keptGB, said.detail.keptGB, said.symbol).accessibilityElement(children: .combine)
        }
    }
}

/// How the engine gets the model, with what it needs for that on the clipboard after the first button. Shellstar downloads nothing.
struct FirstModelNote: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert(state.firstModels.asked?.heading ?? "Get a model", isPresented: Binding(
            get: { state.firstModels.asked != nil && state.screen == .projects },
            set: { if !$0 { state.firstModels.asked = nil } }), presenting: state.firstModels.asked) { said in
            Button(said.take) { state.copyFirstModel(said) }.keyboardShortcut(.defaultAction)
            if let page = said.page { Button("Model Page") { state.firstModels.open(page) } }
            Button("Cancel", role: .cancel) { state.firstModels.asked = nil }
        } message: { Text($0.words) }
    }
}
