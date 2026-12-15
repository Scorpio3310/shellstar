import AppKit

/// What `app-update.json` keeps. See `Store.appUpdate`.
struct AppUpdateRecord: Codable, Equatable, Sendable {
    /// When GitHub last answered, in seconds since 1970.
    var checked: Int?
    /// The version the person chose to skip. A newer one is offered again.
    var skipped: String?

    /// The record without what the app could not have written.
    var sound: AppUpdateRecord {
        AppUpdateRecord(checked: checked.flatMap { $0 > 0 ? $0 : nil }, skipped: skipped.flatMap { HarnessVersion.plain($0) ? $0 : nil })
    }
}

/// A release of Shellstar as GitHub lists it, as far as an update needs it.
struct UpdateRelease: Equatable, Sendable {
    /// The version, from the release's tag: `v1.0.1` is 1.0.1.
    let version: String
    /// What the release says, in Markdown as it was written on GitHub.
    let notes: String
    /// The release's page. Download opens it.
    let page: URL
    /// The disk image, `Shellstar-<version>.dmg`.
    let asset: URL
    /// The disk image's size in bytes, when GitHub says.
    let size: Int64?
    /// Its SHA-256 in lower-case hex, when GitHub says.
    let digest: String?
}

/// What asking GitHub came to.
enum UpdateCheck: Equatable, Sendable {
    case found(UpdateRelease)
    /// Nothing newer: no release, none newer than this one, or no repository to ask. A private repository
    /// answers an anonymous request with 404, so that counts as nothing new as well.
    case none
    case failed(UpdateProblem)
}

/// Why a check did not come to an answer, in plain words.
enum UpdateProblem: Equatable, Sendable {
    case unreachable
    case refused(Int)
    case unreadable
    /// `SHELLSTAR_UPDATE_FEED` names an address that is not asked.
    case nowhere

    var text: String {
        switch self {
        case .unreachable: "Could not reach GitHub. Try again later."
        case .refused: "GitHub turned the request away. Try again later."
        case .unreadable: "GitHub's answer could not be read."
        case .nowhere: "SHELLSTAR_UPDATE_FEED names no address that may be asked."
        }
    }
}

/// Where new versions are listed: the releases of the app's repository on GitHub, read through GitHub's API
/// without an account. The request names the repository and carries the app's version in its User-Agent, and
/// nothing else: no key, no cookie, nothing about the person, their projects or their Mac.
enum UpdateFeed {
    static let repository = "Scorpio3310/shellstar"
    static let standard = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=20")!
    /// The releases page, for a release that names no page of its own.
    static let page = URL(string: "https://github.com/\(repository)/releases")!
    /// The most that is read of the list. Twenty releases with long notes are some hundred kilobytes.
    static let most = 8 << 20
    /// The largest disk image that is taken. Shellstar's is some tens of megabytes.
    static let largest: Int64 = 1 << 30

    /// The disk image a release carries, as `release.sh` names it.
    static func asset(_ version: String) -> String { "Shellstar-\(version).dmg" }
    static func agent(_ running: String) -> String { "Shellstar/\(running)" }

    /// `SHELLSTAR_UPDATE_FEED` names another list with the same shape, for the checks and for trying an update:
    /// a whole address, https, or http to this Mac only. Anything else there means that nothing is asked. A copy
    /// with a team, as a release is, asks GitHub whatever it says, as it keeps to its team whatever
    /// `SHELLSTAR_UPDATE_TRUST` says: only a copy built and signed on this Mac takes either.
    static func source(_ environment: [String: String] = ProcessInfo.processInfo.environment, team: String?) -> URL? {
        guard team == nil, let named = environment["SHELLSTAR_UPDATE_FEED"] else { return standard }
        guard let url = URL(string: named), allowed(url, loopback: true), url.fragment == nil else { return nil }
        return url
    }
    static func loopback(_ url: URL) -> Bool { ["127.0.0.1", "localhost", "::1"].contains(url.host ?? "") }
    /// An address that may be asked: https anywhere, or plain http to this Mac where `loopback` allows it.
    /// Never one with a name and password in it.
    static func allowed(_ url: URL, loopback allowsLoopback: Bool) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return scheme == "https" || scheme == "http" && allowsLoopback && loopback(url)
    }
    /// The version a tag stands for: `v1.0.1` and `1.0.1` are 1.0.1. A tag with more to it, as a preview's has,
    /// is no version.
    static func version(tag: String) -> String? {
        let text = tag.first == "v" || tag.first == "V" ? String(tag.dropFirst()) : tag
        return HarnessVersion.plain(text) ? text : nil
    }
    /// A digest as GitHub gives it, `sha256:` and 64 hex digits, as lower-case hex. Nil for any other kind.
    static func sha256(_ digest: String) -> String? {
        let parts = digest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].lowercased() == "sha256" else { return nil }
        let hex = parts[1].lowercased()
        return hex.count == 64 && hex.allSatisfy({ ("0" ... "9").contains($0) || ("a" ... "f").contains($0) }) ? hex : nil
    }

    /// The releases a list holds that an update could come from: published, not a preview, tagged with a version
    /// and carrying the disk image of that version. Nil when the list is not one.
    /// `loopback` lets a disk image be fetched over http from this Mac, as a list from a stand-in on it may say.
    static func releases(in data: Data, loopback: Bool = false) -> [UpdateRelease]? {
        guard data.count <= most, let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        return list.compactMap { ($0 as? [String: Any]).flatMap { release($0, loopback: loopback) } }
    }
    private static func release(_ entry: [String: Any], loopback: Bool) -> UpdateRelease? {
        func present(_ value: Any?) -> Any? { value is NSNull ? nil : value }
        guard entry["draft"] as? Bool != true, entry["prerelease"] as? Bool != true,
              let tag = entry["tag_name"] as? String, let version = version(tag: tag),
              let assets = entry["assets"] as? [[String: Any]],
              let asset = assets.first(where: { $0["name"] as? String == asset(version) }),
              let link = (asset["browser_download_url"] as? String).flatMap(URL.init(string:)), allowed(link, loopback: loopback)
        else { return nil }
        // A size or a digest that GitHub gives has to be one. A release that says something odd is passed over.
        var size: Int64?
        if let value = present(asset["size"]) {
            guard let number = value as? Int, number > 0, Int64(number) <= largest else { return nil }
            size = Int64(number)
        }
        var digest: String?
        if let value = present(asset["digest"]) {
            guard let text = value as? String, let hex = sha256(text) else { return nil }
            digest = hex
        }
        // Download opens the release's own page, when that is one of the repository's on GitHub.
        let named = (entry["html_url"] as? String).flatMap(URL.init(string:))
        let page = named.flatMap { url in
            url.scheme == "https" && url.host == "github.com"
                && url.path.lowercased().hasPrefix("/\(repository.lowercased())/releases") && url.user == nil ? url : nil
        } ?? self.page
        let notes = String((entry["body"] as? String ?? "").prefix(200_000))
        return UpdateRelease(version: version, notes: notes, page: page, asset: link, size: size, digest: digest)
    }
    /// The newest release that is newer than the one that runs. Nil when there is none.
    static func newest(in releases: [UpdateRelease], than running: String) -> UpdateRelease? {
        releases.filter { HarnessVersion.newer($0.version, than: running) }.max { HarnessVersion.newer($1.version, than: $0.version) }
    }

    /// Asks the list for a release newer than `running`. No answer, a refusal and an answer that cannot be read
    /// are problems to report; 404 is an answer: there is nothing to have.
    @concurrent static func ask(_ url: URL, running: String, timeout: TimeInterval = 15) async -> UpdateCheck {
        let session = URLSession(configuration: configuration(for: url, timeout: timeout, accept: "application/vnd.github+json", running: running),
                                 delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(from: url) } catch { return .failed(.unreachable) }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { return .failed(.unreadable) }
        if status == 404 { return .none }
        guard status == 200 else { return .failed(.refused(status)) }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > most { return .failed(.unreadable) }
            }
        } catch { return .failed(.unreachable) }
        guard let found = releases(in: data, loopback: url.scheme == "http" && loopback(url)) else { return .failed(.unreadable) }
        return newest(in: found, than: running).map(UpdateCheck.found) ?? .none
    }
    /// A session that keeps nothing: no cookie, no cache, no credential. Its only words about the app are its name
    /// and version, in the User-Agent that GitHub asks every request to have, and nothing about the person.
    static func configuration(for url: URL, timeout: TimeInterval, accept: String, running: String) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout * 2, 30)
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        // A language of its own, or URLSession would name the person's own.
        config.httpAdditionalHeaders = ["Accept": accept, "Accept-Language": "en", "User-Agent": agent(running)]
        // A stand-in on this Mac is reached directly. A proxy has no part in that.
        if loopback(url) { config.connectionProxyDictionary = [:] }
        return config
    }
}

/// When the next look at GitHub is due by itself: a day after the last answer, while the person leaves it on.
enum UpdateSchedule {
    static let day: TimeInterval = 24 * 3600
    /// How often the app wakes to see whether a check is due. A check that found no network is tried again then.
    static let tick = Duration.seconds(3600)

    static func due(checked: Date?, now: Date, automatic: Bool) -> Bool {
        guard automatic else { return false }
        guard let checked else { return true }
        let gap = now.timeIntervalSince(checked)
        // A clock that was set back by more than an hour must not hold the checks off for as long.
        return gap >= day || gap < -3600
    }
}

/// The app's own updates: once a day, or when asked, it asks GitHub for a newer release, offers it in a window, and on
/// request downloads it, checks that the same developer signed it, and hands over to a copy of itself that swaps the
/// two apps once this one has quit. Nothing is downloaded or installed before the person chooses Install and Relaunch.
@MainActor @Observable
final class SoftwareUpdate {
    /// What the last look at GitHub found, or that one is under way.
    enum Phase: Equatable {
        case idle, checking, current
        case available(UpdateRelease)
        case failed(String)
    }
    /// Where an install of the release that was found stands.
    enum Progress: Equatable {
        case none
        case downloading(received: Int64, total: Int64?)
        case verifying
        /// Checked and copied beside the app, waiting for the app to quit.
        case ready
        /// The app has been asked to quit, so that the worker can swap the apps.
        case relaunching
        case failed(String)

        /// Whether something runs that the window waits for.
        var busy: Bool {
            switch self {
            case .downloading, .verifying, .relaunching: true
            case .none, .ready, .failed: false
            }
        }
    }

    /// The app menu's item, after About.
    static let menuTitle = "Check for Updates…"

    let store: Store
    /// The version that runs. The checks set another, because their program has none.
    var running: String
    /// Set by the checks and the renders, as well as by the checks for updates themselves.
    var phase = Phase.idle
    var progress = Progress.none
    /// Whether this copy can put a new version in its own place, and why not. Looked at when a release is found.
    var place = UpdatePlace.unknown
    /// Whether GitHub is asked once a day. `PickerState` saves it.
    var automatic = true
    /// On a first start, until the first project is opened: the daily look waits, so that the welcome screen, which
    /// shows the choice, comes before any question to GitHub. `PickerState` sets it.
    var held = false {
        didSet { if oldValue, !held, loop != nil { Task { await tick() } } }
    }
    /// When GitHub last answered.
    var checked: Date?
    /// The version the person chose to skip.
    private(set) var skipped: String?

    /// Where to ask, whose signature an update needs, and where this app is. Read once, when first needed.
    /// The checks hand in their own.
    var setup: UpdateSetup {
        get {
            if let chosen { return chosen }
            let made = UpdateSetup.current()
            chosen = made
            return made
        }
        set { chosen = newValue }
    }
    @ObservationIgnored private var chosen: UpdateSetup?
    /// The release that was announced in this run, so that the hourly look does not announce it again.
    @ObservationIgnored private var announced: String?
    /// The window was closed while GitHub was being asked, so the answer does not bring it back.
    @ObservationIgnored private var unwanted = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var skipSaves = 0
    /// The new app beside the installed one, once it has been checked.
    @ObservationIgnored private(set) var handOff: UpdateHandOff?

    // What the app delegate does for it. The checks hand in stand-ins: they must never show a window or quit.
    /// Shows the update window and brings it forward.
    @ObservationIgnored var show: () -> Void = {}
    /// Says that a release was found by the daily check, without taking the keyboard.
    @ObservationIgnored var announce: (UpdateRelease) -> Void = { _ in }
    /// Takes the update window away.
    @ObservationIgnored var dismiss: () -> Void = {}
    /// Quits the app the way Quit does, so that the worker can take over.
    @ObservationIgnored var quit: () -> Void = {}
    @ObservationIgnored var openPage: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Starts the worker that swaps the apps once this one has quit.
    @ObservationIgnored var spawn: (UpdateHandOff) throws -> Void = { try UpdateWorker.launch($0) }
    @ObservationIgnored var fetch: @Sendable (_ feed: URL, _ running: String) async -> UpdateCheck = { await UpdateFeed.ask($0, running: $1) }
    @ObservationIgnored var clock: () -> Date = { Date() }

    init(store: Store, running: String = version) {
        self.store = store
        self.running = running
    }

    /// The release that was found. Nil while there is none.
    var release: UpdateRelease? {
        if case .available(let release) = phase { release } else { nil }
    }
    /// Whether the release that was found is the version the person skipped. Asked for, it shows all the same, and
    /// says so.
    var releaseSkipped: Bool { release.map { $0.version == skipped } ?? false }

    /// Reads what the settings folder keeps. A save on its way wins over what the file still says.
    func reload() {
        let record = store.appUpdateRecord()
        if let time = record.checked.map({ Date(timeIntervalSince1970: TimeInterval($0)) }), time > checked ?? .distantPast { checked = time }
        if skipSaves == 0, skipped != record.skipped { skipped = record.skipped }
    }

    /// Starts the daily look: soon after the start when a day has passed since the last answer, and then each hour,
    /// with some leeway for macOS, whether it is due. Only the app does this, and only once.
    func begin(after delay: Duration = .seconds(5)) {
        guard loop == nil else { return }
        // Read here as well, so that a check the person turned off is never asked before the window has read its files.
        automatic = store.appUpdates
        reload()
        loop = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while !Task.isCancelled {
                do {
                    guard let update = self else { return }
                    await update.tick()
                }
                try? await Task.sleep(for: UpdateSchedule.tick, tolerance: .seconds(600))
            }
        }
    }
    /// One look at the clock: asks GitHub when a check is due and nothing is being installed.
    func tick() async {
        guard !held, UpdateSchedule.due(checked: checked, now: clock(), automatic: automatic), phase != .checking,
              !progress.busy, progress != .ready else { return }
        await check(manual: false)
    }
    /// Turned on again, the check that is due comes soon. `PickerState` calls this once the choice is saved.
    func automaticChanged() {
        guard automatic, loop != nil else { return }
        Task { await tick() }
    }

    /// Asks GitHub for a newer release. `manual` is the person asking, from the menu or Settings: then a release that
    /// is found shows its window even when it was skipped, and a problem is said. A daily look that fails says nothing
    /// and keeps what was known, and one that finds a release announces it once, unless it was skipped.
    func check(manual: Bool) async {
        guard phase != .checking, !progress.busy else { return }
        let setup = setup
        guard let feed = setup.feed else {
            if manual { phase = .failed(UpdateProblem.nowhere.text) }
            return
        }
        let before = phase
        phase = .checking
        unwanted = false
        let answer = await fetch(feed, running)
        switch answer {
        case .found(let release):
            noteChecked()
            // Another release than the one that was being installed: what was made ready for that one goes.
            if before != .available(release) { stop() }
            place = UpdatePlace.of(setup)
            phase = .available(release)
            if manual { if !unwanted { show() } } else if release.version != skipped && announced != release.version {
                announced = release.version
                announce(release)
            }
        case .none:
            noteChecked()
            stop()
            phase = .current
        case .failed(let problem):
            setup.log.say("Checking for updates at \(feed.absoluteString) failed: \(problem.text)")
            phase = manual ? .failed(problem.text) : before
        }
    }
    private func noteChecked() {
        let now = clock()
        checked = now
        let stamp = Int(now.timeIntervalSince1970)
        save { try $0.note(appChecked: stamp) }
    }

    /// Install and Relaunch: downloads the release, checks it, puts it beside the app and asks the app to quit.
    /// Where this copy cannot replace itself, it is Download instead.
    func install() {
        guard let release, !progress.busy else { return }
        // Installing a version that was skipped takes the skip back.
        if releaseSkipped { remember(skipped: nil) }
        if progress == .ready, handOff != nil { relaunch(); return }
        guard place.installable else { download(); return }
        let setup = setup, running = running
        progress = .downloading(received: 0, total: release.size)
        setup.log.say("Installing Shellstar \(release.version) in place of \(running) at \(setup.app.path), from \(release.asset.absoluteString).")
        work = Task { [weak self] in
            do {
                let handOff = try await UpdateInstaller.prepare(release, setup: setup, running: running,
                    progress: { received, total in Task { @MainActor in self?.downloaded(received, of: total) } },
                    verifying: { Task { @MainActor in self?.verifying() } })
                guard let self, !Task.isCancelled else { UpdateInstaller.discard(handOff); return }
                setup.log.say("Shellstar \(release.version) is checked and waits at \(handOff.staged.path).")
                self.handOff = handOff
                self.progress = .ready
                self.relaunch()
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError) else { return }
                let text = (error as? UpdateFailure)?.text ?? "The update could not be installed."
                setup.log.say("Installing Shellstar \(release.version) failed: \(text) (\(error))")
                self.progress = .failed(text)
            }
        }
    }
    private func downloaded(_ received: Int64, of total: Int64?) {
        guard case .downloading = progress else { return }
        progress = .downloading(received: received, total: total ?? release?.size)
    }
    private func verifying() {
        guard case .downloading = progress else { return }
        progress = .verifying
    }
    private func relaunch() {
        progress = .relaunching
        quit()
    }
    /// The quit was cancelled, as when the person keeps their running chats. The new app stays ready.
    func quitCancelled() {
        if progress == .relaunching { progress = .ready }
    }
    /// The app is about to end. After Install and Relaunch the worker takes over; otherwise what was made ready goes.
    @discardableResult
    func terminating() -> Bool {
        guard progress == .relaunching, let handOff else { stop(); return false }
        do {
            try spawn(handOff)
            setup.log.say("Shellstar quits, and the worker puts \(handOff.staged.path) in place of \(handOff.installed.path).")
            return true
        } catch {
            setup.log.say("The worker could not be started, so nothing is installed: \(error)")
            UpdateInstaller.discard(handOff)
            self.handOff = nil
            return false
        }
    }

    /// Download: the release's page, for a copy that cannot replace itself.
    func download() {
        guard let release else { return }
        openPage(release.page)
        dismiss()
    }
    /// Skip This Version: the daily look no longer announces it. A newer one is announced again.
    func skip() {
        guard let release else { return }
        remember(skipped: release.version)
        stop()
        dismiss()
    }
    /// Later: the window goes, and so does a download under way. The next daily look offers the release again, also
    /// one that was skipped: Later in the window that shows it takes the skip back.
    func later() {
        if phase == .checking { unwanted = true }
        if releaseSkipped { remember(skipped: nil) }
        stop()
        dismiss()
    }
    private func remember(skipped version: String?) {
        skipped = version
        skipSaves += 1
        save({ try $0.skip(appVersion: version) }, then: { [weak self] in self?.skipSaves -= 1 })
    }
    /// The window was closed. While the app quits to install, what is ready stays for the worker.
    func closed() {
        if phase == .checking { unwanted = true }
        guard progress != .relaunching else { return }
        stop()
    }
    /// Cancel: the download or the check stops, and what was made ready goes.
    func cancel() { stop() }
    private func stop() {
        work?.cancel()
        work = nil
        if let handOff {
            UpdateInstaller.discard(handOff)
            self.handOff = nil
        }
        if progress != .relaunching && progress != .none { progress = .none }
    }

    /// Saves away from the main thread, one change after the other. A file that cannot be written costs the record,
    /// not the update: the next start checks a day early, or offers a skipped version once more.
    private func save(_ change: @escaping @Sendable (Store) throws -> Void, then: (@MainActor () -> Void)? = nil) {
        let previous = saving, store = store
        saving = Task {
            await previous?.value
            await Task.detached(priority: .utility) { try? change(store) }.value
            then?()
        }
    }
    /// Returns once what was asked to be saved is saved.
    func settled() async {
        while let last = saving {
            await last.value
            if last == saving { break }
        }
    }

    // MARK: What the window and Settings say

    /// The line of the Latest Version row in Settings. Nil while there is nothing to say but what the row says itself.
    var line: String? {
        switch phase {
        case .checking: return "Checking for updates…"
        case .available(let release):
            return release.version == skipped ? "You skipped version \(release.version)." : "Version \(release.version) is available."
        case .failed(let text): return text
        case .current: return "\(appName) is up to date." + (checked.map { " Checked \(Self.when($0, now: clock()))." } ?? "")
        case .idle: return checked.map { "Last checked \(Self.when($0, now: clock()))." }
        }
    }
    /// "today at 14:05", "yesterday at 9:12", or "on 3 Dec 2026", in the Mac's own way of writing them.
    static func when(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current, time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday at \(time)"
        }
        return "on " + date.formatted(date: .abbreviated, time: .omitted)
    }
    /// What the window says under its progress bar.
    var progressLine: String {
        switch progress {
        case .downloading(let received, let total):
            let got = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
            return total.map { "Downloading… \(got) of \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file))" } ?? "Downloading… \(got)"
        case .verifying: return "Checking the new version and its signature…"
        case .ready, .relaunching: return "Quitting to install the new version…"
        case .failed(let text): return text
        case .none: return ""
        }
    }
}
