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
    /// An app on disk, by its signature: the identifier it was signed with, which its Info.plist must name as well,
    /// and the team. Nil for an app whose Info.plist names another identifier than its signature does.
    static func of(_ app: URL) -> UpdateIdentity? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              let found = identity(of: code, bundle: nil),
              UpdateInstaller.info(app)?["CFBundleIdentifier"] as? String == found.identifier else { return nil }
        return found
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

/// Whose signature a new version needs. A release is signed with a Developer ID and notarized by Apple, and an update
/// must be the same: a Developer ID certificate of the same team, under Apple's own chain, for the same identifier,
/// with Apple's notarization. A download carries no quarantine, which would have macOS ask about it at the first open
/// after every update, so Gatekeeper does not look at it of itself: the app asks it, and Apple, before the swap (see
/// `UpdateRevocation`). A copy that has no team, as one built on this Mac, cannot tell an update from anything else,
/// so it installs none.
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
            guard let developer = Self.developerID(team) else { return nil }
            return "anchor apple generic and identifier \"\(identity.identifier)\" and \(developer) and notarized"
        }
        return self == .adhoc ? "identifier \"\(identity.identifier)\"" : nil
    }
    /// The requirement for the disk image a release comes in, checked before the image is attached, so that macOS
    /// reads no image that the developer did not make: signed with the same Developer ID and notarized, as release.sh
    /// signs and staples it. Its identifier is its file name, so it names none. With the test switch, a copy without a
    /// team takes an image with any valid signature, but never one without.
    func imageRequirement(for identity: UpdateIdentity?) -> String? {
        guard let identity, UpdateIdentity.plain(identifier: identity.identifier) else { return nil }
        if let team = identity.team {
            guard let developer = Self.developerID(team) else { return nil }
            return "anchor apple generic and \(developer) and notarized"
        }
        return self == .adhoc ? "always" : nil
    }
    /// A Developer ID Application certificate of the team: Apple's Developer ID intermediate, and the leaf's
    /// Developer ID mark. Apple Development and Apple Distribution certificates of the same team have neither.
    private static func developerID(_ team: String) -> String? {
        guard UpdateIdentity.plain(team: team) else { return nil }
        return "certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(team)\""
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
    /// How a release's signatures are checked with Apple, for the checks to hand in their own. See `revocationCheck`.
    var revocation: UpdateRevocation? = nil

    var requirement: String? { trust.requirement(for: identity) }
    var imageRequirement: String? { trust.imageRequirement(for: identity) }
    /// Apple's checks for a copy with a team, and none for one without, whose test updates Apple never signed.
    var revocationCheck: UpdateRevocation? { revocation ?? (identity?.team == nil ? nil : .apple) }

    static func current(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> UpdateSetup {
        let identity = UpdateIdentity.running()
        return UpdateSetup(feed: UpdateFeed.source(environment, team: identity?.team), identity: identity, trust: UpdateTrust(environment),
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
    case unsigned, download, status(Int), size, digest, imageSignature(String), image, missing, foreign, version(String), older,
         signature(String), revoked(String), gatekeeper(String), unconfirmed(String), copy, full, worker

    var text: String {
        switch self {
        case .unsigned: UpdatePlace.unsigned.reason
        case .download: "The download did not finish. Try again later."
        case .status: "GitHub did not hand over the download. Try again later."
        case .size: "The download is not the size GitHub said it is."
        case .digest: "The download does not match the checksum GitHub gave for it."
        case .imageSignature: "The disk image is not signed by the developer of \(appName)."
        case .image: "The disk image could not be opened."
        case .missing: "The disk image does not hold \(appName).app."
        case .foreign: "The disk image holds another app than \(appName)."
        case .version(let found): "The app in the disk image is version \(AppVersion.words(found)), not the one GitHub named."
        case .older: "The app in the disk image is not newer than this one."
        case .signature: "The new app is not signed by the developer of this one."
        case .revoked: "Apple has revoked the signature of the new version, so it is not installed."
        case .gatekeeper: "Gatekeeper refuses the new version, as macOS would refuse to open it."
        case .unconfirmed: "\(appName) could not ask Apple whether the new version's signature still holds. Check that this Mac is online, then try again."
        case .copy: "The new app could not be put beside this one."
        case .full: "There is not enough room on the disk for the new version. Make some room, then try again."
        case .worker: "The installer could not be started, so \(appName) stays as it is. The release's page on GitHub has the new version to install by hand."
        }
    }

    /// What to say of an error: that the disk is full where the error or one under it says so, else `other`.
    static func of(_ error: Error?, or other: UpdateFailure) -> UpdateFailure {
        var next = error as NSError?
        while let error = next {
            switch (error.domain, error.code) {
            case (NSPOSIXErrorDomain, Int(ENOSPC)), (NSPOSIXErrorDomain, Int(EDQUOT)), (NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue): return .full
            default: next = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return other
    }
}

/// Whether Apple still stands behind the signature of a release. A code requirement says who signed it and that it was
/// notarized, as the signature says it; it does not say whether Apple has revoked the certificate or the
/// notarization since, which it does for code that turned out harmful. Two checks do:
///
/// - Each certificate the signature has, asked of Apple's OCSP server with a positive answer required. Without one,
///   as with no network, the check fails: a signature check that asks Apple only when it can (the
///   `kSecCSEnforceRevocationChecks` flag) passes offline after a few seconds of trying, and so does Gatekeeper.
/// - Gatekeeper's assessment of the new app, `spctl --assess --type execute`, as when an app is opened: it asks Apple
///   about the notarization as well, and has the system's own list of what it no longer opens.
///
/// The disk image gets the first before it is attached; the new app both, once it is staged and before the swap.
struct UpdateRevocation: Sendable {
    enum Outcome: Equatable, Sendable {
        case holds
        case revoked(String)
        /// Gatekeeper said no, for a reason other than a revocation.
        case refused(String)
        /// Apple could not be asked, or did not answer.
        case unknown(String)
    }
    var image: @Sendable (URL) -> Outcome
    var app: @Sendable (URL) -> Outcome

    static let apple = UpdateRevocation(image: { certificates(of: $0) }, app: { app in
        let certificates = certificates(of: app)
        return certificates == .holds ? gatekeeper(app) : certificates
    })

    /// Throws the failure an outcome stands for, and logs what was found. `what`: the code, for the log.
    func confirm(_ outcome: Outcome, of what: String, log: UpdateLog) throws {
        switch outcome {
        case .holds: return
        case .revoked(let problem):
            log.say("\(what): Apple has revoked its signature: \(problem)")
            throw UpdateFailure.revoked(problem)
        case .refused(let problem):
            log.say("\(what): Gatekeeper refuses it: \(problem)")
            throw UpdateFailure.gatekeeper(problem)
        case .unknown(let problem):
            log.say("\(what): Apple could not be asked whether its signature holds: \(problem)")
            throw UpdateFailure.unconfirmed(problem)
        }
    }

    /// The certificates of a signature, each with a positive OCSP answer from Apple. Blocks while it asks.
    static func certificates(of code: URL) -> Outcome {
        var signed: SecStaticCode?, information: CFDictionary?
        guard SecStaticCodeCreateWithPath(code as CFURL, [], &signed) == errSecSuccess, let signed,
              SecCodeCopySigningInformation(signed, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let certificates = (information as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate], !certificates.isEmpty
        else { return .unknown("Its certificates cannot be read.") }
        let flags = CFOptionFlags(kSecRevocationOCSPMethod | kSecRevocationRequirePositiveResponse)
        guard let revocation = SecPolicyCreateRevocation(flags) else { return .unknown("No revocation policy.") }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificates as CFArray, [SecPolicyCreateBasicX509(), revocation] as CFArray, &trust) == errSecSuccess,
              let trust else { return .unknown("Its certificates cannot be checked.") }
        SecTrustSetNetworkFetchAllowed(trust, true)
        var error: CFError?
        if SecTrustEvaluateWithError(trust, &error) { return .holds }
        let code = error.map { OSStatus(CFErrorGetCode($0)) } ?? errSecInternalError
        return trusted(code, error.map { CFErrorCopyDescription($0) as String } ?? "Status \(code).")
    }
    /// What a failed evaluation of the certificates means: a revocation, or none known either way.
    static func trusted(_ code: OSStatus, _ text: String) -> Outcome {
        [errSecCertificateRevoked, OSStatus(CSSMERR_TP_CERT_REVOKED)].contains(code) ? .revoked(text) : .unknown(text)
    }

    /// Gatekeeper's assessment, as when the app is opened. Blocks while it asks.
    static func gatekeeper(_ app: URL) -> Outcome {
        assessed(UpdateInstaller.run("/usr/sbin/spctl", ["--assess", "--type", "execute", "-vv", app.path], within: .seconds(120)))
    }
    /// What spctl's answer means: exit 0 is accepted, and one that names a revocation is that.
    static func assessed(_ result: (status: Int32, output: String, errors: String)?) -> Outcome {
        guard let result else { return .unknown("Gatekeeper did not answer.") }
        if result.status == 0 { return .holds }
        let said = (result.errors + result.output).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return said.lowercased().contains("revoked") ? .revoked(said) : .refused(said.isEmpty ? "Status \(result.status)." : said)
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
    /// compared with GitHub's, its own signature checked before macOS reads anything in it, the image attached
    /// read-only where Finder does not show it, Shellstar.app in it checked against the signature of the app that
    /// runs, copied beside the installed app on the same volume, the image detached, and the copy checked again.
    /// For a copy with a team, Apple is asked whether the image's signature and the copy's still hold, and
    /// Gatekeeper about the copy (see `UpdateRevocation`).
    @concurrent static func prepare(_ release: UpdateRelease, setup: UpdateSetup, running: String,
                                    progress: @escaping @Sendable (Int64, Int64?) -> Void,
                                    verifying: @escaping @Sendable () -> Void) async throws -> UpdateHandOff {
        guard let requirement = setup.requirement, let wrapping = setup.imageRequirement, let identity = setup.identity else {
            throw UpdateFailure.unsigned
        }
        let work = fm.temporaryDirectory.appendingPathComponent(mark + UUID().uuidString)
        do { try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { throw UpdateFailure.of(error, or: .download) }
        let root = work.appendingPathComponent("mount")
        let image = work.appendingPathComponent(UpdateFeed.asset(release.version))
        var attaching = false
        defer {
            // Every disk the image still has, on every way out, as macOS lists them for the image: those hdiutil named,
            // and those it could not name after a timeout. See `detachLeft`.
            if attaching { detachLeft(of: image) }
            // Never a folder that still has a disk mounted in it.
            let left = mounts(under: work)
            if left.isEmpty { try? fm.removeItem(at: work) }
            else { setup.log.say("Left \(work.path) in place: \(left.joined(separator: ", ")) is still mounted.") }
        }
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
        // The digest comes from the same answer as the link, so it says only that the download is whole. Who made the
        // image its own signature says, and it is checked before macOS parses a byte of it.
        if let problem = verify(image, requirement: wrapping) {
            setup.log.say("The disk image does not meet \(wrapping): \(problem)")
            throw UpdateFailure.imageSignature(problem)
        }
        // A signature that met the requirement once may have been revoked since: Apple says so, before the image is read.
        let revocation = setup.revocationCheck
        if let revocation { try revocation.confirm(revocation.image(image), of: "The disk image", log: setup.log) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        attaching = true
        let attached = try attach(image, under: root)
        try Task.checkCancellation()
        // One volume, as release.sh makes the image.
        guard attached.volumes.count == 1, let volume = attached.volumes.first else {
            setup.log.say("The disk image has \(attached.volumes.count) volumes, not one.")
            throw UpdateFailure.image
        }
        let found = volume.appendingPathComponent("Shellstar.app")
        guard folder(found.path) else { throw UpdateFailure.missing }
        try check(found, version: release.version, running: running, identifier: identity.identifier, requirement: requirement, log: setup.log)
        // A folder for the new app on the volume of the installed one, which macOS makes for a replacement that
        // is swapped in, and cleans up after.
        let beside: URL
        do { beside = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: setup.app, create: true) }
        catch { throw UpdateFailure.of(error, or: .copy) }
        let staged = beside.appendingPathComponent(setup.app.lastPathComponent)
        do {
            let copied = run("/usr/bin/ditto", [found.path, staged.path], within: .seconds(300))
            guard copied?.status == 0 else {
                setup.log.say("ditto could not copy the new app: \(copied?.errors ?? "it did not run")")
                throw copied?.errors.contains(String(cString: strerror(ENOSPC))) == true ? UpdateFailure.full : .copy
            }
            detach(attached.devices)
            try Task.checkCancellation()
            // The copy is what is installed, so it is the copy that has to pass, Apple's checks and Gatekeeper's too.
            try check(staged, version: release.version, running: running, identifier: identity.identifier, requirement: requirement, log: setup.log)
            if let revocation { try revocation.confirm(revocation.app(staged), of: staged.path, log: setup.log) }
        } catch {
            discard(UpdateHandOff(staged: staged, installed: setup.app))
            throw error
        }
        return UpdateHandOff(staged: staged, installed: setup.app)
    }

    /// Whether an app is the release that was named: this app's identifier, the version GitHub gave, newer than the
    /// one that runs as `AppVersion` orders them (1.0.0-beta.1 before 1.0.0), and signed so that it meets the
    /// requirement, all of its code and every architecture.
    static func check(_ app: URL, version: String, running: String, identifier: String, requirement: String, log: UpdateLog = UpdateLog(url: nil)) throws {
        guard let info = info(app), info["CFBundleIdentifier"] as? String == identifier else { throw UpdateFailure.foreign }
        let found = info["CFBundleShortVersionString"] as? String ?? ""
        guard found == version else { throw UpdateFailure.version(found) }
        guard AppVersion.newer(found, than: running) else { throw UpdateFailure.older }
        if let problem = verify(app, requirement: requirement) {
            log.say("\(app.path) does not meet \(requirement): \(problem)")
            throw UpdateFailure.signature(problem)
        }
    }
    /// What is wrong with the signature of an app or a disk image, or nil when it meets the requirement.
    static func verify(_ app: URL, requirement text: String) -> String? {
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return "It is not code." }
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            return "The requirement cannot be read."
        }
        var error: Unmanaged<CFError>?
        // All of it, strictly, and no link that leads out of the bundle: what such a link points at is not sealed.
        let flags = SecCSFlags(rawValue: SecCSFlags.RawValue(kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode
                                                             | kSecCSRestrictSymlinks))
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

    /// What attaching an image made: every disk, and the folder each volume was mounted at.
    struct Attached: Equatable {
        var devices: [String] = []
        var volumes: [URL] = []
    }
    /// Read-only, not shown in Finder, nothing opened from it, and under a folder of the app's own. Which disks it
    /// made and where its volumes went, hdiutil says in a property list. On macOS 27 hdiutil warns that attach and
    /// detach are deprecated in favour of `diskutil image`; they still work, and only the exit status counts here.
    static func attach(_ image: URL, under root: URL) throws -> Attached {
        let arguments = ["attach", "-plist", "-nobrowse", "-readonly", "-noautoopen", "-mountroot", root.path, image.path]
        guard let ran = run("/usr/bin/hdiutil", arguments, within: .seconds(180)), ran.status == 0 else { throw UpdateFailure.image }
        let attached = entities(Data(ran.output.utf8))
        // A volume that went anywhere else than into the folder is not one the app can be taken from.
        guard !attached.devices.isEmpty, let inside = real(root.path),
              attached.volumes.allSatisfy({ real($0.deletingLastPathComponent().path) == inside }) else {
            detach(attached.devices)
            throw UpdateFailure.image
        }
        return attached
    }
    /// The disks and the volumes' folders in a list of hdiutil's: `system-entities`, each with its `dev-entry` and,
    /// for a volume, its `mount-point`.
    static func entities(_ plist: Data) -> Attached {
        guard let root = (try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [String: Any],
              let entities = root["system-entities"] as? [[String: Any]] else { return Attached() }
        var attached = Attached()
        for entity in entities {
            if let device = entity["dev-entry"] as? String, disk(device) != nil { attached.devices.append(device) }
            if let point = entity["mount-point"] as? String, point.hasPrefix("/") { attached.volumes.append(URL(fileURLWithPath: point, isDirectory: true)) }
        }
        return attached
    }
    /// The disks macOS has attached for an image, by the image's own path: what is left after an attach that ran
    /// out of time, or that said nothing that could be read.
    static func devices(of image: URL) -> [String] {
        guard let path = real(image.path), let ran = run("/usr/bin/hdiutil", ["info", "-plist"], within: .seconds(60)), ran.status == 0,
              let info = (try? PropertyListSerialization.propertyList(from: Data(ran.output.utf8), format: nil)) as? [String: Any],
              let images = info["images"] as? [[String: Any]] else { return [] }
        return images.filter { ($0["image-path"] as? String).flatMap(real) == path }.flatMap { found in
            ((found["system-entities"] as? [[String: Any]]) ?? []).compactMap { $0["dev-entry"] as? String }.filter { disk($0) != nil }
        }
    }
    /// What is left of an image on the way out: the disks macOS lists for the image now, and no other. A disk that
    /// was detached before is not named again, because by then its number may be another disk's, one the person
    /// mounted meanwhile, and a forced detach would take that one away.
    static func detachLeft(of image: URL) { detach(devices(of: image)) }
    /// Detaches each whole disk once, with all of its volumes: the image's own disk first, which takes the disks
    /// made from it along. A disk that is gone already is passed over.
    static func detach(_ devices: [String]) {
        var disks: [String] = []
        for device in devices { if let whole = disk(device), !disks.contains(whole) { disks.append(whole) } }
        for disk in disks where fm.fileExists(atPath: disk) {
            if run("/usr/bin/hdiutil", ["detach", disk, "-quiet"], within: .seconds(60))?.status != 0, fm.fileExists(atPath: disk) {
                _ = run("/usr/bin/hdiutil", ["detach", disk, "-force", "-quiet"], within: .seconds(60))
            }
        }
    }
    /// The whole disk of a device, as "/dev/disk7" for "/dev/disk7s1". Nil for anything that is not a disk's device.
    static func disk(_ device: String) -> String? {
        guard device.hasPrefix("/dev/disk") else { return nil }
        let parts = device.dropFirst("/dev/disk".count).split(separator: "s", omittingEmptySubsequences: false)
        guard let number = parts.first, !parts.contains(where: { $0.isEmpty || !$0.allSatisfy(\.isASCII) || !$0.allSatisfy(\.isNumber) })
        else { return nil }
        return "/dev/disk" + number
    }
    /// The volumes mounted anywhere inside a folder.
    static func mounts(under folder: URL) -> [String] {
        guard let inside = real(folder.path) else { return [] }
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        // A list of its own, as getmntinfo's is shared by every caller.
        var list = Array<statfs>(repeating: statfs(), count: Int(count) + 16)
        let found = list.withUnsafeMutableBufferPointer { getfsstat($0.baseAddress, Int32($0.count * MemoryLayout<statfs>.stride), MNT_NOWAIT) }
        guard found > 0 else { return [] }
        return list.prefix(Int(found)).compactMap { entry in
            var entry = entry
            let point = withUnsafeBytes(of: &entry.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return point.hasPrefix(inside + "/") ? point : nil
        }
    }
    /// A path with every link in it followed, as the kernel sees it.
    static func real(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
    /// A new app that will not be installed goes, and so does the folder macOS made for it, once it is empty.
    static func discard(_ handOff: UpdateHandOff) {
        try? fm.removeItem(at: handOff.staged)
        rmdir(handOff.staged.deletingLastPathComponent().path)
    }

    /// How the names of what an update puts into the temporary folder begin: whose they are is seen by the process's number.
    static let mark = "Shellstar-Update-\(ProcessInfo.processInfo.processIdentifier)-"

    /// Runs a tool of the system with nothing to read, and stops it if it takes longer than it should: what it
    /// printed, and apart from that what it complained about. Nil when it could not start or was stopped.
    static func run(_ tool: String, _ arguments: [String], within limit: Duration) -> (status: Int32, output: String, errors: String)? {
        // What it says goes to files of its own, which never fill up and hold the tool up as a pipe could.
        let name = mark + UUID().uuidString
        let said = fm.temporaryDirectory.appendingPathComponent(name + ".txt"), complained = fm.temporaryDirectory.appendingPathComponent(name + "-errors.txt")
        guard fm.createFile(atPath: said.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              fm.createFile(atPath: complained.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let output = try? FileHandle(forWritingTo: said), let errors = try? FileHandle(forWritingTo: complained) else {
            try? fm.removeItem(at: said)
            try? fm.removeItem(at: complained)
            return nil
        }
        defer {
            try? output.close()
            try? errors.close()
            try? fm.removeItem(at: said)
            try? fm.removeItem(at: complained)
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = errors
        let done = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in done.signal() }
        do { try task.run() } catch { return nil }
        let seconds = Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
        guard done.wait(timeout: .now() + seconds) == .success else {
            task.terminate()
            if done.wait(timeout: .now() + 5) != .success { kill(task.processIdentifier, SIGKILL) }
            return nil
        }
        func text(_ file: URL) -> String {
            (try? FileHandle(forReadingFrom: file)).flatMap { handle in
                defer { try? handle.close() }
                return try? handle.read(upToCount: 1 << 20)
            }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        return (task.terminationStatus, text(said), text(complained))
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
        do { try fm.moveItem(at: location, to: destination) } catch { problem.withLock { $0 = $0 ?? .of(error, or: .download) } }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let found = problem.withLock { $0 }
        let continuation = waiting.withLock { value in defer { value = nil }; return value }
        if let found { continuation?.resume(throwing: found) }
        else if (error as? URLError)?.code == .cancelled { continuation?.resume(throwing: CancellationError()) }
        else if error != nil || !fm.fileExists(atPath: destination.path) { continuation?.resume(throwing: UpdateFailure.of(error, or: .download)) }
        else { continuation?.resume() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // GitHub sends a release's file on to its storage. Only ever to https, or within this Mac for a stand-in.
        completionHandler(request.url.map { UpdateFeed.allowed($0, loopback: loopback) } == true ? request : nil)
    }
}

/// The last step, in a process of its own: the app's own executable, started from the app with a hidden first
/// argument, before anything of the app's own is set up. It takes nothing on trust from its command line.
/// It runs only as the child of the app that is quitting, takes only an app of its own identifier and team, newer
/// than the installed one, from the folder macOS made for it beside the installed app, and checks that once more
/// before it swaps the two with one atomic rename. It checks the app in place after the swap, and swaps back if that
/// fails; only then does it remove the old app and open the new one. Anything it refuses, it leaves where it is.
enum UpdateWorker {
    static let argument = "--shellstar-update-worker"
    /// What the worker tells the app once it has seen that the app started it. The app waits for it before it goes
    /// on quitting: a process whose parent has ended is launchd's child, and could not tell who started it.
    static let ready = "ready\n"

    /// What the worker opens when it is done: the app in its place, or, when the app is not there any more, the copy
    /// that Launch Services knows by its identifier, wherever it was moved.
    enum Opening: Equatable, Sendable {
        case app(URL)
        case identifier(String)
    }
    /// Why the worker would not go on, for the log.
    struct Refusal: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    /// Starts the worker for this process, and returns once the worker has said that this process started it. It runs
    /// from the app's own bundle, where the program must still be this app's own code, as its signature's hash says,
    /// because it runs with the app's standing with macOS. Not from a copy of the program alone: macOS ends a copy of a
    /// Developer ID app's program that runs outside its bundle at once, since its signature names the bundle's
    /// Info.plist. The swap moves the bundle away and removes it while the worker runs, which a running program
    /// outlives: it keeps the file it was started from until it ends.
    @discardableResult
    static func launch(_ handOff: UpdateHandOff, pid: pid_t = getpid(), executable: URL? = Bundle.main.executableURL,
                       code: Data? = ownCode(), environment: [String: String]? = nil, answer limit: Duration = .seconds(10)) throws -> Process {
        guard let executable, let code else { throw UpdateFailure.worker }
        // The kernel runs only pages that match the hash its signature names, so the same hash is the same code.
        guard self.code(of: executable) == code else { throw UpdateFailure.worker }
        let answers = Pipe()
        let task = Process()
        task.executableURL = executable
        task.arguments = [argument, String(pid), handOff.staged.path, handOff.installed.path]
        if let environment { task.environment = environment }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = answers
        task.standardError = FileHandle.nullDevice
        try task.run()
        defer { try? answers.fileHandleForReading.close() }
        guard heard(answers.fileHandleForReading.fileDescriptor, from: task, within: limit) else {
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            throw UpdateFailure.worker
        }
        return task
    }
    /// Whether macOS runs the worker: the app's program, started with the hidden argument alone, answers 64 at once
    /// and does nothing else. Asked before the app quits to install, so that a worker that would not start leaves the
    /// app open and says so, rather than quitting with nothing to put the new version in place and open it again.
    static func startable(executable: URL? = Bundle.main.executableURL, code: Data? = ownCode(), within limit: Duration = .seconds(10)) -> Bool {
        guard let executable, let code, self.code(of: executable) == code,
              let ran = UpdateInstaller.run(executable.path, [argument], within: limit) else { return false }
        return ran.status == 64
    }
    /// Whether the worker said it is ready in time. It says nothing when it refuses to start, and ends.
    private static func heard(_ descriptor: Int32, from task: Process, within limit: Duration) -> Bool {
        let deadline = ContinuousClock.now + limit
        var said: [UInt8] = []
        var ended = false
        while said.count < ready.utf8.count, ContinuousClock.now < deadline {
            // What it wrote before it ended is still read: one more look once it has.
            ended = ended || !task.isRunning
            var watch = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let found = poll(&watch, 1, ended ? 0 : 100)
            if found < 0 && errno != EINTR { return false }
            if found <= 0 {
                if ended { return false }
                continue
            }
            var bytes = [UInt8](repeating: 0, count: ready.utf8.count - said.count)
            let count = read(descriptor, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            said += bytes.prefix(count)
        }
        return said == Array(ready.utf8)
    }
    /// The hash of this process's own code, as macOS loaded it.
    static func ownCode() -> Data? {
        var running: SecCode?, code: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code else { return nil }
        return hash(of: code)
    }
    /// The hash a program's signature names for its code, for the architecture this runs as.
    static func code(of program: URL) -> Data? {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        var code: SecStaticCode?
        let attributes = [kSecCodeAttributeArchitecture as String: architecture] as CFDictionary
        guard SecStaticCodeCreateWithPathAndAttributes(program as CFURL, [], attributes, &code) == errSecSuccess, let code else { return nil }
        return hash(of: code)
    }
    private static func hash(of code: SecStaticCode) -> Data? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    }

    /// The worker's command line: the process to wait for, the new app and the installed one. It answers 64 to
    /// anything else, 0 when the new app is in place, and 1 when the old one stays.
    static func main(_ arguments: [String]) -> Int32 {
        // Read before anything else, while the app waits for the answer below.
        let parent = getppid()
        guard arguments.count == 3, let pid = pid_t(arguments[0]), pid > 1, arguments[1].hasPrefix("/"), arguments[2].hasPrefix("/")
        else { return 64 }
        let log = UpdateLog.standard
        // Only the app that quits starts the worker, as its child, with its own process number. Started any other
        // way, as by Launch Services, whose processes are launchd's children, it does nothing at all.
        guard parent == pid else {
            log.say("Refused: process \(pid) did not start this one. Nothing was changed.")
            return 1
        }
        // The app may have gone by the time anything else is written here.
        signal(SIGPIPE, SIG_IGN)
        _ = ready.withCString { write(STDOUT_FILENO, $0, strlen($0)) }
        let null = Darwin.open("/dev/null", O_WRONLY)
        if null >= 0 {
            dup2(null, STDOUT_FILENO)
            close(null)
        }
        // Process starts it in a process group of its own already, so what ends the app's group does not end it. A session
        // of its own as well: an app started from a terminal hangs up with it, and the worker must not.
        setsid()
        signal(SIGHUP, SIG_IGN)
        return run(pid: pid, staged: URL(fileURLWithPath: arguments[1]), installed: URL(fileURLWithPath: arguments[2]),
                   log: log, trust: UpdateTrust())
    }

    /// Waits for `pid` to end, then puts `staged` in place of `installed`. `own` is the signature of the app this is a
    /// copy of, which says what may be replaced and by what. `open` opens an app, as Finder would. `swapped` is for the
    /// checks: what happens right after the swap.
    static func run(pid: pid_t, staged: URL, installed: URL, log: UpdateLog, trust: UpdateTrust, identity own: UpdateIdentity? = .running(),
                    patience: Duration = .seconds(120), open: (Opening) -> Bool = reopen, swapped: () -> Void = {}) -> Int32 {
        log.say("Asked by Shellstar (process \(pid)) to put \(staged.path) in place of \(installed.path) once it has quit.")
        guard let own, let requirement = trust.requirement(for: own) else {
            log.say("This copy's signature names no developer that an update could be checked against. Nothing was changed.")
            return 1
        }
        /// Opens the app in the installed place, or, when it is not there, the app of this identifier wherever it is now.
        func relaunch(_ app: URL?) {
            if let app, folder(app.path) { log.say(open(.app(app)) ? "Opened \(app.path)." : "Could not open \(app.path).") }
            else { log.say(open(.identifier(own.identifier)) ? "Opened \(own.identifier) where it is now." : "Could not open \(own.identifier).") }
        }
        /// Turned down before anything was changed: nothing is removed, and once the app has quit, it opens again.
        func refuse(_ reason: String, reopening app: URL?) -> Int32 {
            log.say(reason + " Nothing was changed.")
            if exited(pid, within: patience) { relaunch(app) }
            return 1
        }
        guard let home = resolved(installed), home.pathExtension == "app" else {
            // Not opened by its path: it is not known to be this app.
            return refuse("\(installed.path) is not there.", reopening: nil)
        }
        // Only this app is replaced: by its signature's identifier, which its Info.plist names too, and its team.
        guard UpdateIdentity.of(home) == own, let current = version(of: home) else {
            log.say("\(home.path) is not \(own.identifier) as this copy is signed. Nothing was changed.")
            return 1
        }
        var new: URL, newer: String
        do { (new, newer) = try candidate(staged, beside: home, identifier: own.identifier, newer: current, requirement: requirement) }
        catch { return refuse(error.reason, reopening: home) }

        guard exited(pid, within: patience) else {
            // The app still runs, so nothing is opened: it is there already. The new app passed, so it may go.
            log.say("Shellstar did not quit in time. Nothing was changed.")
            UpdateInstaller.discard(UpdateHandOff(staged: new, installed: home))
            return 1
        }
        // Once more, now that the app has quit: what the rename swaps is what is there at this moment.
        guard resolved(installed) == home else {
            log.say("\(home.path) was moved away. Nothing was changed.")
            UpdateInstaller.discard(UpdateHandOff(staged: new, installed: home))
            relaunch(home)
            return 1
        }
        do { (new, newer) = try candidate(new, beside: home, identifier: own.identifier, newer: current, requirement: requirement) }
        catch {
            log.say(error.reason + " Nothing was changed.")
            relaunch(home)
            return 1
        }
        guard renamex_np(new.path, home.path, UInt32(RENAME_SWAP)) == 0 else {
            log.say("The two apps could not be swapped: \(String(cString: strerror(errno))). Nothing was changed.")
            UpdateInstaller.discard(UpdateHandOff(staged: new, installed: home))
            relaunch(home)
            return 1
        }
        swapped()
        // The app in place is checked where it now is. What does not pass goes back where it came from.
        if let problem = placed(home, identifier: own.identifier, version: newer, requirement: requirement) {
            if renamex_np(new.path, home.path, UInt32(RENAME_SWAP)) == 0 {
                log.say("The app in place did not pass: \(problem) The old app is back.")
                relaunch(home)
            } else {
                log.say("The app in place did not pass: \(problem) The old app could not be put back: \(String(cString: strerror(errno))). Nothing is opened.")
            }
            return 1
        }
        log.say("The new app is in place at \(home.path).")
        // The old app is where the new one was.
        do { try fm.removeItem(at: new) } catch { log.say("The old app at \(new.path) could not be removed: \(error.localizedDescription)") }
        rmdir(new.deletingLastPathComponent().path)
        relaunch(home)
        return 0
    }

    /// The new app, as the worker takes it: no link, in a folder that macOS made for a replacement beside the
    /// installed app (TemporaryItems/NSIRD_…, on the same volume, the person's own and closed to everyone else), under
    /// the installed app's name, of this app's identifier, newer than the installed one, and signed as it must be.
    /// Its real path and its version.
    static func candidate(_ staged: URL, beside home: URL, identifier: String, newer current: String,
                          requirement: String) throws(Refusal) -> (app: URL, version: String) {
        guard let app = resolved(staged) else { throw Refusal("\(staged.path) is not there, or is a link.") }
        guard app.lastPathComponent == home.lastPathComponent else { throw Refusal("\(app.path) is not named as the installed app is.") }
        let holder = app.deletingLastPathComponent()
        var info = stat(), beside = stat()
        guard holder.lastPathComponent.hasPrefix("NSIRD_"), holder.deletingLastPathComponent().lastPathComponent == "TemporaryItems",
              lstat(holder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o077 == 0
        else { throw Refusal("\(app.path) is not in a folder that macOS made for it.") }
        guard stat(home.deletingLastPathComponent().path, &beside) == 0, beside.st_dev == info.st_dev else {
            throw Refusal("\(app.path) is not on the volume of \(home.path).")
        }
        guard UpdateInstaller.info(app)?["CFBundleIdentifier"] as? String == identifier else { throw Refusal("\(app.path) is not \(identifier).") }
        guard let version = version(of: app), AppVersion.newer(version, than: current) else {
            throw Refusal("\(app.path) is version \(version(of: app) ?? "unknown"), not newer than \(current).")
        }
        if let problem = UpdateInstaller.verify(app, requirement: requirement) { throw Refusal("\(app.path) does not meet \(requirement): \(problem)") }
        return (app, version)
    }
    /// What is wrong with the app in place after the swap, or nil when it is the version that was checked.
    static func placed(_ app: URL, identifier: String, version: String, requirement: String) -> String? {
        guard UpdateInstaller.info(app)?["CFBundleIdentifier"] as? String == identifier, self.version(of: app) == version else {
            return "It is not \(identifier) \(version)."
        }
        return UpdateInstaller.verify(app, requirement: requirement)
    }
    /// The real path of an app's folder: a folder, not a link, with every link above it followed.
    static func resolved(_ app: URL) -> URL? {
        var info = stat()
        guard lstat(app.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, let path = UpdateInstaller.real(app.path) else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    static func version(of app: URL) -> String? { UpdateInstaller.info(app)?["CFBundleShortVersionString"] as? String }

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
    static func reopen(_ target: Opening) -> Bool {
        // Launch Services hears that the old process ended a moment after it has. Asked sooner, it may only bring
        // the ending one forward.
        usleep(500_000)
        switch target {
        case .app(let app):
            _ = LSRegisterURL(app as CFURL, true)
            return UpdateInstaller.run("/usr/bin/open", [app.path], within: .seconds(30))?.status == 0
        case .identifier(let identifier):
            return UpdateInstaller.run("/usr/bin/open", ["-b", identifier], within: .seconds(30))?.status == 0
        }
    }
}
