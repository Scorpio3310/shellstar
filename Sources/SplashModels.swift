import Foundation
import Observation

// Getting a model for Splash and deleting one, by Splash's own installer (install/models.py), as its own app does it. The files go into the
// folder that Hugging Face's programs share, and what has come stays there: a download that was stopped goes on from it.

/// What the installer says, a line of JSON each.
enum SplashStep: Equatable {
    /// Of one repository: a model, its projector and its draft are up to three.
    case download(repo: String, done: Int, total: Int)
    case prepared
    /// Where a draft lies that was fetched alone.
    case component(path: String)
    case removed(bytes: Int)
    case failed(kind: String, message: String, needed: Int?, available: Int?)

    static func read(_ line: some StringProtocol) -> SplashStep? {
        guard line.hasPrefix("{"), let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        func count(_ name: String) -> Int? { (json[name] as? NSNumber)?.intValue }
        switch json["event"] as? String {
        case "download": return .download(repo: json["repo"] as? String ?? "", done: count("done") ?? 0, total: count("total") ?? 0)
        case "prepared": return .prepared
        case "component": return (json["path"] as? String).map { .component(path: $0) }
        case "removed": return .removed(bytes: count("bytes") ?? 0)
        case "error": return .failed(kind: json["kind"] as? String ?? "", message: json["message"] as? String ?? "", needed: count("needed"), available: count("available"))
        default: return nil
        }
    }
    /// Why it did not work, in a sentence.
    static func words(_ id: String, kind: String, message: String, needed: Int?, available: Int?) -> String {
        let repo = id.split(separator: ":").first.map(String.init) ?? id
        switch kind {
        case "disk":
            guard let needed, let available else { return "The disk is full. Free some space, then try again." }
            return "It needs \(SplashDesk.size(needed)) on the disk, and \(SplashDesk.size(available)) is free."
        case "offline": return "Splash couldn’t reach Hugging Face. What has come so far is kept."
        case "interrupted": return "The connection to Hugging Face broke off. What has come so far is kept."
        case "not_found": return "Hugging Face has no public model called \(repo)."
        case "auth": return "Hugging Face lets only accounts with access have \(repo). “hf auth login” in the Terminal app signs you in."
        default:
            let said = printable(message) ? String(message.prefix(300)) : ""
            return said.isEmpty ? "It didn’t work, and Splash didn’t say why." : said
        }
    }
}

/// The downloads for Splash, and the sheet that begins them.
@MainActor @Observable final class SplashDesk {
    /// One that is under way, or was.
    struct Load: Equatable {
        enum Phase: Equatable { case runs, stopped, failed(String) }
        var phase = Phase.runs
        /// What has come of each repository, and how large each is.
        var parts: [String: [Int]] = [:]
        /// The size that Splash's list says, in bytes, until the repositories have said theirs.
        var expected = 0
        /// The model that this is the draft for.
        var draftFor: String?
        var done: Int { parts.values.map { $0[0] }.reduce(0, +) }
        var total: Int { max(expected, parts.values.map { $0[1] }.reduce(0, +)) }
        var share: Double? { total > 0 && done > 0 ? min(1, Double(done) / Double(total)) : nil }
        var runs: Bool { phase == .runs }
        /// "12.4 of 33 GB".
        var words: String {
            switch phase {
            case .failed(let why): why
            case .stopped: done > 0 ? "Stopped at " + SplashDesk.share(done, of: total) : "Stopped"
            case .runs: done == 0 ? "Beginning…" : done >= total ? "Checking what has come…" : SplashDesk.share(done, of: total)
            }
        }
    }
    private(set) var loads: [String: Load] = [:]
    /// The window over which the sheet is open.
    var shown: Asker?
    /// The model that is to be deleted, until the person has said yes or no, and the window it was asked in.
    private(set) var deleting: (model: SplashModel, asker: Asker)?
    private(set) var going: Set<String> = []
    /// A start for which other engines' models have to go first, until the person has said whether they do.
    var lacking: Lacking?
    /// The model that starts once those have gone.
    @ObservationIgnored var clearing: String?
    struct Lacking: Equatable {
        var model: String, held: [SplashRoom.Held], asker: Asker
        /// What it can start with all the same, in GB, as it reads part of itself from the disk then. Nil: it can't.
        var room: Int?
        /// It runs, and is to start again with another context window.
        var again = false
        var title: String { (room == nil ? "Not enough free memory for " : "Little free memory for ") + model }
        var words: String {
            let there = held.count == 1 ? "\(held[0].model) is in memory" : "\(held.count) models are in memory"
            return there + (room == nil ? ", and what is left isn’t enough. " : ". Beside \(held.count == 1 ? "it" : "them") Splash has to read part of this model from the disk, which is slower. ") + SplashRoom.freeing(held)
        }
    }
    /// The other models beside which the person had a model start all the same: they aren't asked again while the app runs.
    @ObservationIgnored var agreed: [String: Set<String>] = [:]
    /// The context window that a model had before the one that was just chosen for it, until it runs with that.
    @ObservationIgnored var chosen: (model: String, before: Int?)?
    /// How often a question about a model's start was answered with no. Whoever waits for the answer looks at it.
    @ObservationIgnored private(set) var declines: [String: Int] = [:]
    /// The most that models may take on this Mac.
    @ObservationIgnored var most = SplashRoom.most
    /// Whether the person is asked something about a model's start.
    func asks(_ id: String) -> Bool { lacking?.model == id || wanting?.model == id || narrow?.model == id }
    /// Cancel, to any of these.
    func decline(_ id: String) {
        if lacking?.model == id { lacking = nil }
        if wanting?.model == id { wanting = nil }
        if narrow?.model == id { narrow = nil }
        declines[id, default: 0] += 1
    }
    /// A start whose context window is too long for the memory there is, with the longest that fits.
    var narrow: Narrow?
    struct Narrow: Equatable { var model: String, asked: Int, fits: Int?, asker: Asker }
    /// A start whose model lacks its draft, until the person has said whether that is downloaded.
    var wanting: Wanting?
    struct Wanting: Equatable {
        var model: String, draft: String, size: Int?, asker: Asker
        var words: String {
            "Splash writes this model with a small second one, its draft, which isn’t on this Mac: \(draft)" + (size.map { ", about \(SplashDesk.size($0))" } ?? "") + ", from Hugging Face. Splash starts once it is here."
        }
    }
    /// The models that start once their drafts are here, by the drafts.
    @ObservationIgnored private var next: [String: String] = [:]
    /// One of those can start now.
    @ObservationIgnored var arrived: @MainActor (String) -> Void = { _ in }
    /// The person had the draft downloaded.
    func fetch(_ wanting: Wanting) {
        self.wanting = nil
        next[wanting.draft] = wanting.model
        get(wanting.draft, size: wanting.size ?? 0, draftFor: wanting.model)
    }
    /// The drafts that a start lacked, by their names, with the model that each is for and about how large it is.
    private(set) var missing: [String: Missing] = [:]
    struct Missing: Equatable { var model: String, size: Int? }
    /// Something of Splash's models has changed.
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    @ObservationIgnored let folder: URL
    /// Where Splash is, for the checks.
    @ObservationIgnored var given: SplashSite?
    @ObservationIgnored var pause = Duration.milliseconds(300)
    /// How long a message still waits once nothing has its model come any more: a yes to a question takes a moment to show.
    @ObservationIgnored var grace = Duration.seconds(15)
    @ObservationIgnored private var running: [String: ProcessEntry] = [:]
    var site: SplashSite { given ?? SplashSite.found(folder) }

    /// The downloads that were begun and haven't come to an end: after a quit they can go on.
    private struct Kept: Codable { var id: String; var draftFor: String?; var pid: pid_t; var started: Int64; var owner: pid_t; var ownerStarted: Int64 }
    private static let file = "splash-downloads.json"

    init(_ folder: URL) { self.folder = folder }

    /// In the units that Hugging Face and Splash say sizes in.
    nonisolated static func size(_ bytes: Int) -> String {
        let gigabytes = Double(bytes) / 1e9
        if gigabytes < 1 { return "\(Int((Double(bytes) / 1e6).rounded())) MB" }
        return (gigabytes >= 100 ? "\(Int(gigabytes.rounded()))" : String(format: "%.1f", gigabytes).replacingOccurrences(of: ".0", with: "")) + " GB"
    }

    /// "12.4 of 33 GB". The unit is said once when both share it.
    nonisolated static func share(_ part: Int, of whole: Int) -> String {
        let text = size(part), all = size(whole)
        return (text.hasSuffix(" GB") && all.hasSuffix(" GB") ? String(text.dropLast(3)) : text) + " of " + all
    }

    // MARK: What there is to get

    /// Whether the Splash that is here can fetch models for the app, as it says how far it is.
    var knows: Bool {
        guard let root = site.root else { return false }
        if let known, known.root == root.path { return known.fetches }
        let fetches = (try? String(contentsOf: root.appendingPathComponent("install/models.py"), encoding: .utf8))?.contains("--json-progress") ?? false
        known = (root.path, fetches)
        return fetches
    }
    @ObservationIgnored private var known: (root: String, fetches: Bool)?
    /// A model's draft isn't here. It is as large as what Splash's list says beyond the model's own files. `asker`: who is asked about it.
    func lacks(_ draft: String, for model: SplashModel, asker: Asker? = nil) {
        let all = SplashSuggestion.all(site).first { $0.id == model.id }.map { $0.size * 1_000_000_000 }
        let size = all.flatMap { all in model.bytes.map { all - $0 } }.flatMap { $0 > 0 ? $0 : nil }
        missing[draft] = Missing(model: model.id, size: size)
        if let asker, loads[draft]?.runs != true { wanting = Wanting(model: model.id, draft: draft, size: size, asker: asker) }
    }
    /// What Splash suggests for this Mac, one of each model.
    func suggestions(memory: Int = SplashSuggestion.memory) -> [SplashSuggestion] { SplashSuggestion.fitting(SplashSuggestion.all(site), memory: memory) }
    /// What is free where Hugging Face's programs keep their files, as far as the app knows: in the home folder.
    @ObservationIgnored var free: @MainActor () -> Int? = {
        (try? homeURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage.map { Int(clamping: $0) }
    }
    /// The downloads that were left as the app ended. A program of them that still runs is stopped: nobody hears it any more.
    func look() {
        for kept in read() where loads[kept.id] == nil {
            if let entry = ProcessTree.entry(kept.pid), !entry.zombie, entry.started == kept.started, entry.group == entry.pid,
               ProcessTree.entry(kept.owner).map({ $0.zombie || $0.started != kept.ownerStarted }) ?? true { killpg(entry.pid, SIGINT) }
            loads[kept.id] = Load(phase: .stopped, draftFor: kept.draftFor)
        }
        guard loads.values.contains(where: { $0.phase == .stopped }) else { return }
        // One that came to its end when the app had gone is a model by now.
        Task {
            let here = await SplashShelf.shared.models(site).map(\.id)
            for id in here where loads[id]?.phase == .stopped { loads[id] = nil; keep { $0.removeAll { $0.id == id } } }
        }
    }
    private func read() -> [Kept] { (try? Data(contentsOf: folder.appendingPathComponent(Self.file))).flatMap { try? JSONDecoder().decode([Kept].self, from: $0) } ?? [] }
    private func keep(_ change: (inout [Kept]) -> Void) {
        var all = read()
        change(&all)
        try? JSONEncoder().encode(all).write(to: folder.appendingPathComponent(Self.file), options: .atomic)
    }

    #if TESTING
    /// As it is while these are under way, for the pictures.
    func show(_ loads: [String: Load], missing: [String: Missing] = [:]) { (self.loads, self.missing) = (loads, missing) }
    #endif

    // MARK: Getting one

    /// The installer's own command line.
    private func words(_ words: [String]) -> [String]? {
        let site = site
        guard let root = site.root, let python = site.python else { return nil }
        return site.command([python, "-s", "-u", root.appendingPathComponent("install/models.py").path] + words)
    }
    /// Downloads a model with its draft, or a draft alone for a model that is here already, and goes on with one that was stopped. `size`: what it is
    /// said to take, in bytes.
    func get(_ id: String, size: Int = 0, draftFor: String? = nil) {
        guard loads[id]?.runs != true, SplashServer.named(id) else { return }
        // Each run has a file of its own: the one before may still be on its way out, and takes its file with it.
        let site = site, before = loads[id], name = "splash-download-\(Recipe.digest(id))", log = folder.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8)).log")
        loads[id] = Load(expected: max(size, before?.expected ?? 0), draftFor: draftFor ?? before?.draftFor)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for old in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where old.hasPrefix(name) { try? fm.removeItem(at: folder.appendingPathComponent(old)) }
        guard let words = words(loads[id]?.draftFor == nil ? ["--model", id, "prepare", "--json-progress"] : ["component", "--kind", "draft", "--repo", id]),
              let pid = EngineRun.detach(words[0], Array(words.dropFirst()), environment: site.environment, log: log.path), let entry = ProcessTree.entry(pid)
        else { loads[id]?.phase = .failed("Splash’s installer could not be started."); return }
        SplashServer.collect(pid)
        running[id] = entry
        let draft = loads[id]?.draftFor, owner = ProcessTree.entry(getpid())?.started ?? 0
        keep { $0.removeAll { $0.id == id }; $0.append(Kept(id: id, draftFor: draft, pid: pid, started: entry.started, owner: getpid(), ownerStarted: owner)) }
        Task { await follow(id, entry, log) }
    }
    /// Reads what the installer says until it has ended.
    private func follow(_ id: String, _ entry: ProcessEntry, _ log: URL) async {
        var at = 0, last: SplashStep?, over = false
        while !over {
            // Looked at before the lines are read: what it wrote as its last is there then.
            over = !ProcessTree.alive(entry)
            let data = await Self.read(log, from: UInt64(at))
            // Whole lines alone. The rest is read again.
            let end = over ? data.endIndex : (data.lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex)
            at += end - data.startIndex
            for step in String(decoding: data[data.startIndex ..< end], as: UTF8.self).split(whereSeparator: \.isNewline).compactMap(SplashStep.read) {
                if case .download(let repo, let done, let total) = step { loads[id]?.parts[repo] = [done, total] } else { last = step }
            }
            if !over { try? await Task.sleep(for: pause) }
        }
        try? fm.removeItem(at: log)
        guard running[id] == entry else { return }
        running[id] = nil
        switch last {
        case .prepared?, .component?:
            if case .component(let path)? = last, let model = loads[id]?.draftFor { await SplashShelf.shared.keep(draft: path, for: model, site) }
            (loads[id], missing[id]) = (nil, nil)
            keep { $0.removeAll { $0.id == id } }
            changed()
            if let model = next.removeValue(forKey: id) { arrived(model) }
        case .failed(let kind, let message, let needed, let available)?:
            loads[id]?.phase = .failed(SplashStep.words(id, kind: kind, message: message, needed: needed, available: available))
        default:
            // Cancel, or it ended without a word.
            if loads[id]?.runs == true { loads[id]?.phase = .failed(SplashStep.words(id, kind: "", message: "", needed: nil, available: nil)) }
        }
    }
    @concurrent private static func read(_ file: URL, from offset: UInt64) async -> Data {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return Data() }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        return (try? handle.readToEnd()) ?? Data()
    }
    /// Stops it. What has come stays, and it can go on.
    func cancel(_ id: String) {
        guard let entry = running[id], loads[id]?.runs == true else { return }
        loads[id]?.phase = .stopped
        guard entry.group == entry.pid, ProcessTree.alive(entry) else { return }
        killpg(entry.pid, SIGINT)
        // As Splash's own app does: what has come is in Hugging Face's folder, and stays.
        Task { try? await Task.sleep(for: .seconds(5)); if ProcessTree.alive(entry) { killpg(entry.pid, SIGKILL) } }
    }
    /// The app ends, and what it fetches with it. The next time it can go on.
    func quit() { for id in running.keys { cancel(id) } }

    // MARK: Deleting one

    func ask(delete model: SplashModel) { if !going.contains(model.id) { deleting = (model, .now) } }
    func keepIt() { deleting = nil }
    static func question(_ model: SplashModel) -> String {
        (model.bytes.map { "This frees about \(size($0)). " } ?? "") + "It lies in the folder that programs share for models from Hugging Face, so another app that uses it loses it too. Splash can download it again."
    }
    /// The person said yes. Why it did not go is handed back.
    func delete(_ model: SplashModel) async -> String? {
        deleting = nil
        let site = site
        // Not while it runs, nor one that is oMLX's.
        guard model.folder == nil else { return "\(model.id) lies in oMLX’s folder. Delete it there." }
        guard !SplashServer.running(site).contains(where: { $0.model == model.id }) else { return "Splash runs \(model.id) now. Unload it first." }
        guard let words = words(["--model", model.id, "remove"]), going.insert(model.id).inserted else { return nil }
        defer { going.remove(model.id) }
        let said = await Harness.output(of: words, environment: site.environment, patience: .seconds(120))
        let steps = String(decoding: said ?? Data(), as: UTF8.self).split(whereSeparator: \.isNewline).compactMap(SplashStep.read)
        changed()
        if steps.contains(where: { if case .removed = $0 { true } else { false } }) { return nil }
        for case .failed(let kind, let message, let needed, let available) in steps { return "\(model.id) is still here: " + SplashStep.words(model.id, kind: kind, message: message, needed: needed, available: available) }
        return "Splash did not delete \(model.id)."
    }
}
