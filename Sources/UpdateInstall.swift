import Foundation
import CoreServices
import Security
import CryptoKit
import Synchronization

/// Who signed an app: its bundle identifier, and the team of the Developer ID certificate it was signed with.
/// The team is nil for an app signed for this Mac alone, as `./build-app.sh` signs it unless told otherwise.
struct UpdateIdentity: Equatable, Sendable {
    let identifier: String
    let team: String?

    /// The app that runs, by its own signature as macOS loaded it.
    static func running() -> UpdateIdentity? {
        var code: SecCode?, staticCode: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return identity(of: staticCode, bundle: Bundle.main.bundleIdentifier)
    }
    /// An app on disk, by the identifier in its Info.plist and the team in its signature.
    static func of(_ app: URL) -> UpdateIdentity? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        return identity(of: code, bundle: UpdateInstaller.info(app)?["CFBundleIdentifier"] as? String)
    }
    private static func identity(of code: SecStaticCode, bundle: String?) -> UpdateIdentity? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any], let identifier = bundle ?? values[kSecCodeInfoIdentifier as String] as? String
        else { return nil }
        return UpdateIdentity(identifier: identifier, team: values[kSecCodeInfoTeamIdentifier as String] as? String)
    }
    /// A bundle identifier as Apple allows it: letters, digits, hyphens and dots. Nothing that could end the quotes
    /// of a code requirement.
    static func plain(identifier: String) -> Bool {
        !identifier.isEmpty && identifier.count <= 255 && identifier.unicodeScalars.allSatisfy {
            ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) || ("0" ... "9").contains($0) || $0 == "." || $0 == "-"
        }
    }
    /// A team as Apple gives one: ten capitals and digits.
    static func plain(team: String) -> Bool {
        team.count == 10 && team.unicodeScalars.allSatisfy { ("A" ... "Z").contains($0) || ("0" ... "9").contains($0) }
    }
}

/// Whose signature a new version needs. A release is signed with a Developer ID, and an update must be signed by the
/// same team, for the same identifier, under Apple's own certificate chain. A copy that has no team, as one built on
/// this Mac, cannot tell an update from anything else, so it installs none.
enum UpdateTrust: Equatable, Sendable {
    case developer
    /// `SHELLSTAR_UPDATE_TRUST=adhoc`: a copy signed for this Mac alone takes a new app that is signed the same way, as
    /// long as its identifier is this app's. A switch for the checks and for trying an update end to end. Whoever can
    /// set the app's environment can change the app itself as well, so it opens nothing that was closed to them.
    case adhoc

    init(_ environment: [String: String] = ProcessInfo.processInfo.environment) {
        self = environment["SHELLSTAR_UPDATE_TRUST"] == "adhoc" ? .adhoc : .developer
    }
    /// The code requirement a new app must meet, made from the signature of the app that runs. Nil when there is none
    /// that could be trusted: then nothing is installed. A copy with a team keeps to its team whatever this says.
    func requirement(for identity: UpdateIdentity?) -> String? {
        guard let identity, UpdateIdentity.plain(identifier: identity.identifier) else { return nil }
        if let team = identity.team {
            guard UpdateIdentity.plain(team: team) else { return nil }
            return "anchor apple generic and identifier \"\(identity.identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        }
        return self == .adhoc ? "identifier \"\(identity.identifier)\"" : nil
    }
}

/// A few lines about each update, in `~/Library/Logs/Shellstar/Update.log`, where Console finds them. The worker
/// runs with no window, so this is where it says what it did.
struct UpdateLog: Sendable {
    let url: URL?

    static var standard: UpdateLog {
        #if TESTING
        // The checks hand in a log of their own. Nothing they do lands in the person's own logs.
        UpdateLog(url: nil)
        #else
        UpdateLog(url: homeURL.appendingPathComponent("Library/Logs/Shellstar/Update.log"))
        #endif
    }
    func say(_ line: String) {
        guard let url else { return }
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Kept short: past 256 KB it starts again.
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 256 * 1024 { try? fm.removeItem(at: url) }
        let text = Data("\(Date().formatted(.iso8601)) [\(getpid())] \(line)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: text)
        } else {
            try? text.write(to: url)
        }
    }
}

/// Everything an update needs to know about where it runs. The app reads it from itself; the checks hand in theirs.
struct UpdateSetup: Sendable {
    /// The list of releases. Nil when `SHELLSTAR_UPDATE_FEED` names something that is not asked.
    var feed: URL?
    /// The signature of the app that runs.
    var identity: UpdateIdentity?
    var trust: UpdateTrust
    /// The app bundle that an update replaces.
    var app: URL
    var log: UpdateLog

    var requirement: String? { trust.requirement(for: identity) }

    static func current(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> UpdateSetup {
        UpdateSetup(feed: UpdateFeed.source(environment), identity: .running(), trust: UpdateTrust(environment),
                    app: Bundle.main.bundleURL.resolvingSymlinksInPath(), log: .standard)
    }
}

/// Whether the app can put a new version in its own place, and if not, why. Where it cannot, the window offers
/// Download, which opens the release's page.
enum UpdatePlace: Equatable, Sendable {
    case installable
    /// Signed for this Mac alone, so no update could be told from anything else.
    case unsigned
    /// macOS runs it from a copy of its own (App Translocation), because it was opened where it was downloaded.
    case translocated
    /// On a volume that cannot be written, such as the disk image it came on.
    case readOnly
    /// In a folder the person cannot change, or the app itself is theirs to read only.
    case locked
    /// Not found where it says it is.
    case unknown

    var installable: Bool { self == .installable }
    var reason: String {
        switch self {
        case .installable: ""
        case .unsigned: "This copy of \(appName) was built on this Mac, so it can't install updates itself."
        case .translocated: "macOS runs \(appName) from a temporary place. Move it to Applications to install updates."
        case .readOnly: "\(appName) runs from a disk image. Drag it to Applications to install updates."
        case .locked: "\(appName) is in a folder you can't change, so it can't replace itself."
        case .unknown: "\(appName) can't find the app it runs from."
        }
    }

    static func of(_ setup: UpdateSetup) -> UpdatePlace {
        guard setup.requirement != nil else { return .unsigned }
        let app = setup.app
        guard app.pathExtension == "app", folder(app.path) else { return .unknown }
        if app.path.contains("/AppTranslocation/") { return .translocated }
        if (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true { return .readOnly }
        // The swap renames the app and its folder's entry for it, so both have to be the person's to change.
        guard access(app.deletingLastPathComponent().path, W_OK) == 0, access(app.path, W_OK) == 0 else { return .locked }
        return .installable
    }
}

/// Why an update was not installed, in plain words. The log has the details.
enum UpdateFailure: Error, Equatable {
    case unsigned, download, status(Int), size, digest, image, missing, foreign, version(String), older, signature(String), copy, worker

    var text: String {
        switch self {
        case .unsigned: UpdatePlace.unsigned.reason
        case .download: "The download did not finish. Try again later."
        case .status: "GitHub did not hand over the download. Try again later."
        case .size: "The download is not the size GitHub said it is."
        case .digest: "The download does not match the checksum GitHub gave for it."
        case .image: "The disk image could not be opened."
        case .missing: "The disk image does not hold \(appName).app."
        case .foreign: "The disk image holds another app than \(appName)."
        case .version(let found): "The app in the disk image is version \(found), not the one GitHub named."
        case .older: "The app in the disk image is not newer than this one."
        case .signature: "The new app is not signed by the developer of this one."
        case .copy: "The new app could not be put beside this one."
        case .worker: "The installer could not be started."
        }
    }
}

/// The new app, checked and copied beside the installed one on the same volume, and the app it replaces.
struct UpdateHandOff: Equatable, Sendable {
    let staged: URL
    let installed: URL
}

/// Downloading, checking and staging a release. Each step refuses what it does not expect, and nothing it leaves
/// behind is used before it has been checked again.
enum UpdateInstaller {
    /// Gets the release ready to be swapped in: the disk image downloaded into a folder of its own, its digest
    /// compared with GitHub's, the image attached read-only where Finder does not show it, Shellstar.app in it
    /// checked against the signature of the app that runs, copied beside the installed app on the same volume, the
    /// image detached, and the copy checked again.
    @concurrent static func prepare(_ release: UpdateRelease, setup: UpdateSetup, running: String,
                                    progress: @escaping @Sendable (Int64, Int64?) -> Void,
                                    verifying: @escaping @Sendable () -> Void) async throws -> UpdateHandOff {
        guard let requirement = setup.requirement, let identity = setup.identity else { throw UpdateFailure.unsigned }
        let work = fm.temporaryDirectory.appendingPathComponent("Shellstar-Update-" + UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let mount = work.appendingPathComponent("mount")
        defer {
            if mounted(mount) { detach(mount) }
            // Never a folder that still has a disk mounted in it.
            if mounted(mount) { setup.log.say("Left \(work.path) in place: the disk image is still attached.") }
            else { try? fm.removeItem(at: work) }
        }
        let image = work.appendingPathComponent(UpdateFeed.asset(release.version))
        let loopback = release.asset.scheme == "http" && UpdateFeed.loopback(release.asset)
        try await UpdateDownload.fetch(release.asset, to: image, size: release.size, running: running, loopback: loopback, progress: progress)
        try Task.checkCancellation()
        verifying()
        if let digest = release.digest {
            let found = try sha256(of: image)
            guard found == digest else {
                setup.log.say("The disk image's SHA-256 is \(found), and GitHub gave \(digest).")
                throw UpdateFailure.digest
            }
        }
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        try attach(image, at: mount)
        try Task.checkCancellation()
        let found = mount.appendingPathComponent("Shellstar.app")
        guard folder(found.path) else { throw UpdateFailure.missing }
        try check(found, version: release.version, running: running, identifier: identity.identifier, requirement: requirement, log: setup.log)
        // A folder for the new app on the volume of the installed one, which macOS makes for a replacement that
        // is swapped in, and cleans up after.
        let beside: URL
        do { beside = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: setup.app, create: true) }
        catch { throw UpdateFailure.copy }
        let staged = beside.appendingPathComponent(setup.app.lastPathComponent)
        do {
            guard run("/usr/bin/ditto", [found.path, staged.path], within: .seconds(300))?.status == 0 else { throw UpdateFailure.copy }
            detach(mount)
            try Task.checkCancellation()
            // The copy is what is installed, so it is the copy that has to pass.
            try check(staged, version: release.version, running: running, identifier: identity.identifier, requirement: requirement, log: setup.log)
        } catch {
            discard(UpdateHandOff(staged: staged, installed: setup.app))
            throw error
        }
        return UpdateHandOff(staged: staged, installed: setup.app)
    }

    /// Whether an app is the release that was named: this app's identifier, the version GitHub gave, newer than the
    /// one that runs, and signed so that it meets the requirement, all of its code and every architecture.
    static func check(_ app: URL, version: String, running: String, identifier: String, requirement: String, log: UpdateLog = UpdateLog(url: nil)) throws {
        guard let info = info(app), info["CFBundleIdentifier"] as? String == identifier else { throw UpdateFailure.foreign }
        let found = info["CFBundleShortVersionString"] as? String ?? ""
        guard found == version else { throw UpdateFailure.version(found) }
        guard HarnessVersion.newer(found, than: running) else { throw UpdateFailure.older }
        if let problem = verify(app, requirement: requirement) {
            log.say("\(app.path) does not meet \(requirement): \(problem)")
            throw UpdateFailure.signature(problem)
        }
    }
    /// What is wrong with an app's signature, or nil when it meets the requirement.
    static func verify(_ app: URL, requirement text: String) -> String? {
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return "It is not code." }
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            return "The requirement cannot be read."
        }
        var error: Unmanaged<CFError>?
        let flags = SecCSFlags(rawValue: SecCSFlags.RawValue(kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode))
        let status = SecStaticCodeCheckValidityWithErrors(code, flags, requirement, &error)
        guard status == errSecSuccess else {
            return error.map { CFErrorCopyDescription($0.takeRetainedValue()) as String } ?? "Status \(status)."
        }
        return nil
    }
    static func info(_ app: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")), data.count <= 1 << 20 else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Read-only, not shown in Finder, nothing opened from it, and at a place of the app's own choosing.
    static func attach(_ image: URL, at mount: URL) throws {
        let arguments = ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, image.path]
        guard run("/usr/bin/hdiutil", arguments, within: .seconds(180))?.status == 0, mounted(mount) else { throw UpdateFailure.image }
    }
    static func detach(_ mount: URL) {
        guard mounted(mount) else { return }
        if run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"], within: .seconds(60))?.status != 0 {
            _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"], within: .seconds(60))
        }
    }
    /// Whether a disk is mounted at a folder: the folder is on another device than the one around it.
    static func mounted(_ folder: URL) -> Bool {
        var inner = stat(), outer = stat()
        guard stat(folder.path, &inner) == 0, stat(folder.deletingLastPathComponent().path, &outer) == 0 else { return false }
        return inner.st_dev != outer.st_dev
    }
    /// A new app that will not be installed goes, and so does the folder macOS made for it, once it is empty.
    static func discard(_ handOff: UpdateHandOff) {
        try? fm.removeItem(at: handOff.staged)
        rmdir(handOff.staged.deletingLastPathComponent().path)
    }

    /// Runs a tool of the system with nothing to read, and stops it if it takes longer than it should. Nil when it
    /// could not start or was stopped.
    static func run(_ tool: String, _ arguments: [String], within limit: Duration) -> (status: Int32, output: String)? {
        // What it says goes to a file of its own, which never fills up and holds the tool up as a pipe could.
        let said = fm.temporaryDirectory.appendingPathComponent("Shellstar-Update-\(UUID().uuidString).txt")
        guard fm.createFile(atPath: said.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = try? FileHandle(forWritingTo: said) else { return nil }
        defer {
            try? handle.close()
            try? fm.removeItem(at: said)
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = handle
        task.standardError = handle
        let done = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in done.signal() }
        do { try task.run() } catch { return nil }
        let seconds = Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
        guard done.wait(timeout: .now() + seconds) == .success else {
            task.terminate()
            if done.wait(timeout: .now() + 5) != .success { kill(task.processIdentifier, SIGKILL) }
            return nil
        }
        let output = (try? Data(contentsOf: said)).map { String(decoding: $0.prefix(64 * 1024), as: UTF8.self) } ?? ""
        return (task.terminationStatus, output)
    }
}

/// One download of a disk image into a file: over https, or over http from this Mac where the list came from there;
/// following GitHub's redirect to its storage only to another https address; no larger than GitHub said; with its
/// progress as it comes. Cancelling the task that waits cancels the download.
final class UpdateDownload: NSObject, URLSessionDownloadDelegate, Sendable {
    private let destination: URL
    private let size: Int64?
    private let loopback: Bool
    private let progress: @Sendable (Int64, Int64?) -> Void
    private let waiting = Mutex<CheckedContinuation<Void, Error>?>(nil)
    private let problem = Mutex<UpdateFailure?>(nil)
    private let reported = Mutex(Date.distantPast)

    private init(destination: URL, size: Int64?, loopback: Bool, progress: @escaping @Sendable (Int64, Int64?) -> Void) {
        self.destination = destination
        self.size = size
        self.loopback = loopback
        self.progress = progress
    }

    static func fetch(_ url: URL, to destination: URL, size: Int64?, running: String, loopback: Bool,
                      progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        let download = UpdateDownload(destination: destination, size: size, loopback: loopback, progress: progress)
        let config = UpdateFeed.configuration(for: url, timeout: 60, accept: "application/octet-stream", running: running)
        config.timeoutIntervalForResource = 30 * 60
        let session = URLSession(configuration: config, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                download.waiting.withLock { $0 = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private var limit: Int64 { size ?? UpdateFeed.largest }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= limit else {
            problem.withLock { $0 = .size }
            downloadTask.cancel()
            return
        }
        // A few times a second is enough for a progress bar.
        let now = Date()
        let due = reported.withLock { last in
            guard now.timeIntervalSince(last) >= 0.1 || totalBytesWritten == totalBytesExpectedToWrite else { return false }
            last = now
            return true
        }
        if due { progress(totalBytesWritten, size ?? (totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil)) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file is gone once this returns, so it is checked and moved now.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let length = ((try? fm.attributesOfItem(atPath: location.path))?[.size] as? NSNumber)?.int64Value ?? -1
        if status != 200 { problem.withLock { $0 = $0 ?? .status(status) }; return }
        if length > limit || size.map({ length != $0 }) == true { problem.withLock { $0 = $0 ?? .size }; return }
        do { try fm.moveItem(at: location, to: destination) } catch { problem.withLock { $0 = $0 ?? .download } }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let found = problem.withLock { $0 }
        let continuation = waiting.withLock { value in defer { value = nil }; return value }
        if let found { continuation?.resume(throwing: found) }
        else if (error as? URLError)?.code == .cancelled { continuation?.resume(throwing: CancellationError()) }
        else if error != nil || !fm.fileExists(atPath: destination.path) { continuation?.resume(throwing: UpdateFailure.download) }
        else { continuation?.resume() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // GitHub sends a release's file on to its storage. Only ever to https, or within this Mac for a stand-in.
        completionHandler(request.url.map { UpdateFeed.allowed($0, loopback: loopback) } == true ? request : nil)
    }
}

/// The last step, in a process of its own: a copy of the app's executable, started from a temporary folder with a
/// hidden first argument, before anything of the app's own is set up. It waits for the app to quit, checks the new
/// app once more, swaps the two with one atomic rename, removes the old one and opens the new one. When anything
/// fails on the way, the old app stays where it was and is opened again.
enum UpdateWorker {
    static let argument = "--shellstar-update-worker"
    /// The temporary folder a copy runs from. The copy removes it when it is done.
    static let prefix = "Shellstar-Update-Worker-"

    /// Starts the worker for this process. The executable is copied first, because the bundle it is in is about to
    /// be swapped out and removed.
    @discardableResult
    static func launch(_ handOff: UpdateHandOff, pid: pid_t = getpid(), executable: URL? = Bundle.main.executableURL,
                       environment: [String: String]? = nil) throws -> Process {
        guard let executable else { throw UpdateFailure.worker }
        let folder = fm.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The name Activity Monitor shows for it.
        let copy = folder.appendingPathComponent("Shellstar Update")
        try fm.copyItem(at: executable, to: copy)
        let task = Process()
        task.executableURL = copy
        task.arguments = [argument, String(pid), handOff.staged.path, handOff.installed.path]
        if let environment { task.environment = environment }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        return task
    }

    /// The worker's command line: the process to wait for, the new app and the installed one. It answers 64 to
    /// anything else, 0 when the new app is in place, and 1 when the old one stays.
    static func main(_ arguments: [String]) -> Int32 {
        guard arguments.count == 3, let pid = pid_t(arguments[0]), pid > 1, arguments[1].hasPrefix("/"), arguments[2].hasPrefix("/")
        else { return 64 }
        // Process starts it in a process group of its own already, so what ends the app's group does not end it. A session
        // of its own as well: an app started from a terminal hangs up with it, and the worker must not.
        setsid()
        signal(SIGHUP, SIG_IGN)
        let status = run(pid: pid, staged: URL(fileURLWithPath: arguments[1]), installed: URL(fileURLWithPath: arguments[2]),
                         log: .standard, trust: UpdateTrust())
        // The copy that runs this removes its own folder, and only a folder that the app made for it.
        if let path = Bundle.main.executablePath {
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
            if folder.lastPathComponent.hasPrefix(prefix),
               folder.deletingLastPathComponent().resolvingSymlinksInPath() == fm.temporaryDirectory.resolvingSymlinksInPath() {
                try? fm.removeItem(at: folder)
            }
        }
        return status
    }

    /// Waits for `pid` to end, then puts `staged` in place of `installed`. `open` opens an app, as Finder would.
    static func run(pid: pid_t, staged: URL, installed: URL, log: UpdateLog, trust: UpdateTrust,
                    patience: Duration = .seconds(120), open: (URL) -> Bool = reopen) -> Int32 {
        log.say("Waiting for Shellstar (process \(pid)) to quit, to put \(staged.path) in place of \(installed.path).")
        let handOff = UpdateHandOff(staged: staged, installed: installed)
        guard exited(pid, within: patience) else {
            // The app still runs, so nothing is opened: it is there already.
            log.say("Shellstar did not quit in time. Nothing was changed.")
            UpdateInstaller.discard(handOff)
            return 1
        }
        /// Opens what is in the installed place: the new app after the swap, the old one after a failure.
        func relaunch() {
            guard folder(installed.path) else { log.say("Nothing is at \(installed.path) to open."); return }
            log.say(open(installed) ? "Opened \(installed.path)." : "Could not open \(installed.path).")
        }
        func refuse(_ reason: String) -> Int32 {
            log.say(reason + " The old app stays.")
            UpdateInstaller.discard(handOff)
            relaunch()
            return 1
        }
        guard folder(installed.path) else { return refuse("\(installed.path) is not there.") }
        guard folder(staged.path) else { return refuse("\(staged.path) is not there.") }
        // Checked once more, here and now: the copy is what the rename puts in place.
        guard let identity = UpdateIdentity.of(installed), let requirement = trust.requirement(for: identity) else {
            return refuse("The installed app's signature names no developer that an update could be checked against.")
        }
        guard UpdateInstaller.info(staged)?["CFBundleIdentifier"] as? String == identity.identifier else {
            return refuse("\(staged.path) is not \(identity.identifier).")
        }
        if let problem = UpdateInstaller.verify(staged, requirement: requirement) {
            return refuse("\(staged.path) does not meet \(requirement): \(problem)")
        }
        guard renamex_np(staged.path, installed.path, UInt32(RENAME_SWAP)) == 0 else {
            return refuse("The two apps could not be swapped: \(String(cString: strerror(errno))).")
        }
        log.say("The new app is in place at \(installed.path).")
        // The old app is where the new one was.
        do { try fm.removeItem(at: staged) } catch { log.say("The old app at \(staged.path) could not be removed: \(error.localizedDescription)") }
        rmdir(staged.deletingLastPathComponent().path)
        relaunch()
        return 0
    }

    /// Whether a process has ended, waiting for it at most so long. A process that is gone already has ended.
    static func exited(_ pid: pid_t, within limit: Duration) -> Bool {
        let queue = kqueue()
        guard queue >= 0 else { return false }
        defer { close(queue) }
        var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                            fflags: UInt32(NOTE_EXIT), data: 0, udata: nil)
        guard kevent(queue, &change, 1, nil, 0, nil) == 0 else { return errno == ESRCH }
        let deadline = ContinuousClock.now + limit
        while true {
            let left = deadline - ContinuousClock.now
            guard left > .zero else { return false }
            var timeout = timespec(tv_sec: Int(left.components.seconds), tv_nsec: Int(left.components.attoseconds / 1_000_000_000))
            var event = kevent()
            let count = kevent(queue, nil, 0, &event, 1, &timeout)
            if count > 0 { return true }
            if count < 0 && errno != EINTR { return kill(pid, 0) != 0 && errno == ESRCH }
        }
    }
    /// Opens an app as Finder would, and says whether macOS took it. Launch Services hears of the new version first,
    /// so that Finder and the Dock do not go on showing the old one's.
    static func reopen(_ app: URL) -> Bool {
        // Launch Services hears that the old process ended a moment after it has. Asked sooner, it may only bring
        // the ending one forward.
        usleep(500_000)
        _ = LSRegisterURL(app as CFURL, true)
        return UpdateInstaller.run("/usr/bin/open", [app.path], within: .seconds(30))?.status == 0
    }
}
