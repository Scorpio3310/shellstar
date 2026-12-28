import AppKit
import SwiftUI
import Network
import Security
import Synchronization

/// A stand-in for GitHub on a loopback port: the list of releases, and disk images byte for byte. It writes down each
/// request with its headers, so that the checks can see what the app says about itself.
final class ReleaseServer: Sendable {
    struct Answer: Sendable {
        var status = 200
        var body = Data()
        var type = "application/json"
        var location: String?
        var delay = 0.0
    }
    struct Request: Sendable {
        /// "GET /path?query".
        let line: String
        /// Lower-case names.
        let headers: [String: String]
    }
    let asked = Mutex<[Request]>([])
    /// By request line. Anything else is 404, as GitHub answers for a repository it does not show.
    let answers = Mutex<[String: Answer]>([:])
    private let listener: NWListener
    var port: Int { Int(listener.port?.rawValue ?? 0) }
    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }
    func answer(_ path: String, _ answer: Answer) { answers.withLock { $0["GET " + path] = answer } }
    var requests: [String] { asked.withLock { $0.map(\.line) } }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: .global())
            self.read(connection, Data())
        }
        listener.start(queue: .global())
        ready.wait()
    }
    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ head: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            var head = head
            head.append(data ?? Data())
            guard let end = head.range(of: Data("\r\n\r\n".utf8)) else {
                if done || error != nil || head.count > 65536 { connection.cancel() } else { self.read(connection, head) }
                return
            }
            self.reply(connection, String(decoding: head[..<end.lowerBound], as: UTF8.self))
        }
    }
    private func reply(_ connection: NWConnection, _ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let line = lines[0].split(separator: " ").prefix(2).joined(separator: " ")
        var headers: [String: String] = [:]
        for field in lines.dropFirst() {
            guard let colon = field.firstIndex(of: ":") else { continue }
            headers[field[..<colon].lowercased()] = field[field.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        asked.withLock { $0.append(Request(line: line, headers: headers)) }
        let answer = answers.withLock { $0[line] } ?? Answer(status: 404, body: Data(#"{"message":"Not Found"}"#.utf8))
        var top = "HTTP/1.1 \(answer.status) Stand-in\r\nContent-Type: \(answer.type)\r\nContent-Length: \(answer.body.count)\r\nConnection: close\r\n"
        if let location = answer.location { top += "Location: \(location)\r\n" }
        let bytes = Data((top + "\r\n").utf8) + answer.body
        DispatchQueue.global().asyncAfter(deadline: .now() + answer.delay) {
            connection.send(content: bytes, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

// The app's own updates: GitHub's list of releases as the app reads it, the daily check and Skip This Version, the
// signature an update needs, a real disk image downloaded from a stand-in, checked, staged and swapped in, the worker
// on its own, the window and the menu item, and the rows in Settings. Nothing here asks GitHub, opens an app or shows
// a window: the requests go to a stand-in on this Mac, and the apps are tiny ones made here.
extension Tests {
    static let updateIdentifier = "io.github.scorpio3310.shellstar.tests"

    static func updater(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("updater")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        updateVersions()
        updateFeed()
        updateChannels()
        updateSchedule()
        try updateStore(root)
        try await updateWindow(root)            // UpdateWindowTests.swift
        updateTrust(root)
        try await updateChecks(root)
        let server = try ReleaseServer()
        defer { server.stop() }
        try await updateRequests(server)
        let images = try updateImages(root)
        try await updateInstall(root, server, images)
        try updateWorker(root)
        try await updateApplication(root, server, images)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        try await updateSettings(root)
    }

    // MARK: What GitHub lists

    private static func updateFeed() {
        check(UpdateFeed.version(tag: "v1.0.1") == "1.0.1" && UpdateFeed.version(tag: "1.2.0") == "1.2.0" && UpdateFeed.version(tag: "V2.0.0") == "2.0.0"
              && UpdateFeed.version(tag: "v1.0.1-beta.2") == "1.0.1-beta.2" && UpdateFeed.version(tag: "v1.0.0-rc.1") == "1.0.0-rc.1"
              && UpdateFeed.version(tag: "v1.0.0-alpha.3") == "1.0.0-alpha.3"
              && UpdateFeed.version(tag: "v1.0.1-preview") == nil && UpdateFeed.version(tag: "v1.0.1-beta") == nil && UpdateFeed.version(tag: "V2.0") == nil
              && UpdateFeed.version(tag: "nightly") == nil && UpdateFeed.version(tag: "v") == nil
              && UpdateFeed.version(tag: "vv1.0.0") == nil && UpdateFeed.version(tag: "v1") == nil,
              "A release's version is its tag without the v, a final version or an alpha, beta or release candidate, and any other tag is no version")
        check(AppVersion.newer("1.0.10", than: "1.0.9") && AppVersion.newer("1.1.0", than: "1.0.9") && AppVersion.newer("2.0.0", than: "1.99.99")
              && !AppVersion.newer("1.0.0", than: "1.0.0") && !AppVersion.newer("1.0.1", than: "dev") && !AppVersion.newer("dev", than: "1.0.0"),
              "Versions are compared number by number, and a build without a version finds nothing newer")
        let upper = String(repeating: "AB", count: 32), lower = String(repeating: "ab", count: 32)
        let link = "https://github.com/Scorpio3310/shellstar/releases/download"
        let list = Data(#"""
        [
         {"tag_name":"v1.3.0","draft":true,"prerelease":false,"body":"Draft",
          "assets":[{"name":"Shellstar-1.3.0.dmg","size":100,"browser_download_url":"\#(link)/v1.3.0/Shellstar-1.3.0.dmg"}]},
         {"tag_name":"v1.2.0","draft":false,"prerelease":true,
          "assets":[{"name":"Shellstar-1.2.0.dmg","size":100,"browser_download_url":"\#(link)/v1.2.0/Shellstar-1.2.0.dmg"}]},
         {"tag_name":"v1.1.5-beta","draft":false,"prerelease":false,
          "assets":[{"name":"Shellstar-1.1.5-beta.dmg","size":100,"browser_download_url":"\#(link)/v1.1.5-beta/Shellstar-1.1.5-beta.dmg"}]},
         {"tag_name":"v1.1.4","draft":false,"prerelease":false,"assets":[]},
         {"tag_name":"v1.1.3","draft":false,"prerelease":false,
          "assets":[{"name":"Shellstar-1.1.2.dmg","size":100,"browser_download_url":"\#(link)/v1.1.3/Shellstar-1.1.2.dmg"},
                    {"name":"Shellstar-1.1.3.zip","size":100,"browser_download_url":"\#(link)/v1.1.3/Shellstar-1.1.3.zip"}]},
         {"tag_name":"v1.1.2","assets":[{"name":"Shellstar-1.1.2.dmg","size":100,"digest":"md5:abcdef","browser_download_url":"\#(link)/v1.1.2/Shellstar-1.1.2.dmg"}]},
         {"tag_name":"v1.1.1","assets":[{"name":"Shellstar-1.1.1.dmg","size":100,"browser_download_url":"http://github.com/Scorpio3310/shellstar/Shellstar-1.1.1.dmg"}]},
         {"tag_name":"v1.1.0","body":"## What's new\n- **Faster** start","html_url":"https://example.com/Scorpio3310/shellstar/releases/tag/v1.1.0",
          "assets":[{"name":"Shellstar-1.1.0.dmg","size":null,"digest":null,"browser_download_url":"\#(link)/v1.1.0/Shellstar-1.1.0.dmg"}]},
         {"tag_name":"v1.0.9","assets":[{"name":"Shellstar-1.0.9.dmg","size":0,"browser_download_url":"\#(link)/v1.0.9/Shellstar-1.0.9.dmg"}]},
         {"tag_name":"v1.0.8","assets":[{"name":"Shellstar-1.0.8.dmg","size":100,"digest":"sha256:abc","browser_download_url":"\#(link)/v1.0.8/Shellstar-1.0.8.dmg"}]},
         {"tag_name":"v1.0.7","assets":[{"name":"Shellstar-1.0.7.dmg","size":4000000000,"browser_download_url":"\#(link)/v1.0.7/Shellstar-1.0.7.dmg"}]},
         {"tag_name":"v1.0.1","body":"Fixes","html_url":"https://github.com/Scorpio3310/shellstar/releases/tag/v1.0.1",
          "assets":[{"name":"Shellstar-1.0.1.dmg","size":31000000,"digest":"sha256:\#(upper)","browser_download_url":"\#(link)/v1.0.1/Shellstar-1.0.1.dmg"}]},
         "not a release",
         {"tag_name":"v0.9.0","assets":[{"name":"Shellstar-0.9.0.dmg","browser_download_url":"\#(link)/v0.9.0/Shellstar-0.9.0.dmg"}]}
        ]
        """#.utf8)
        guard let found = UpdateFeed.releases(in: list) else { fatalError("FAILED: The list of releases is read") }
        check(found.map(\.version) == ["1.2.0", "1.1.0", "1.0.1", "0.9.0"] && found.map(\.prerelease) == [true, false, false, false],
              "Drafts, tags that are no version, releases without their disk image or with an odd size, digest or http link are passed over; "
              + "a release GitHub marks as a pre-release is listed, with its mark")
        let newest = UpdateFeed.newest(in: found, than: "1.0.0"), second = found[2]
        check(newest?.version == "1.1.0" && newest?.size == nil && newest?.digest == nil && newest?.page == UpdateFeed.page
              && newest?.notes == "## What's new\n- **Faster** start" && newest?.asset.absoluteString == "\(link)/v1.1.0/Shellstar-1.1.0.dmg",
              "The newest release is offered, and Download opens the releases page when the release names a page elsewhere")
        check(second.digest == lower && second.size == 31_000_000 && second.page.absoluteString == "https://github.com/Scorpio3310/shellstar/releases/tag/v1.0.1",
              "GitHub's digest is kept as lower-case hex, with the size and the release's own page")
        check(UpdateFeed.newest(in: found, than: "1.1.0") == nil && UpdateFeed.newest(in: found, than: "1.0.1")?.version == "1.1.0"
              && UpdateFeed.newest(in: [], than: "1.0.0") == nil, "Only a release newer than the one that runs is offered, and on Stable none GitHub marks as a pre-release")
        check(UpdateFeed.newest(in: found, than: "1.1.0", channel: .beta)?.version == "1.2.0",
              "On Beta, the release with a plain tag that GitHub marks as a pre-release is offered: Beta goes by the tag")
        check(UpdateFeed.releases(in: Data(#"{"message":"Not Found"}"#.utf8)) == nil && UpdateFeed.releases(in: Data("<html>".utf8)) == nil
              && UpdateFeed.releases(in: Data("[]".utf8)) == [], "An answer that is not a list cannot be read, and an empty list lists nothing")
        let near = Data(#"[{"tag_name":"v1.0.1","assets":[{"name":"Shellstar-1.0.1.dmg","browser_download_url":"http://127.0.0.1:9/Shellstar-1.0.1.dmg"}]}]"#.utf8)
        check(UpdateFeed.releases(in: near) == [] && UpdateFeed.releases(in: near, loopback: true)?.first?.asset.port == 9,
              "A disk image over plain http is taken only from this Mac, and only from a list that came from it")

        check(UpdateFeed.source([:], team: nil) == UpdateFeed.standard
              && UpdateFeed.standard.absoluteString == "https://api.github.com/repos/Scorpio3310/shellstar/releases?per_page=20",
              "Out of the box the app asks GitHub's API for the releases of Scorpio3310/shellstar")
        func source(_ value: String) -> URL? { UpdateFeed.source(["SHELLSTAR_UPDATE_FEED": value], team: nil) }
        check(UpdateFeed.source(["SHELLSTAR_UPDATE_FEED": "http://127.0.0.1:8123/releases"], team: "ABCDE12345") == UpdateFeed.standard
              && UpdateFeed.source(["SHELLSTAR_UPDATE_FEED": "nonsense"], team: "ABCDE12345") == UpdateFeed.standard,
              "A copy with a team, as a release is, asks GitHub whatever SHELLSTAR_UPDATE_FEED says")
        check(source("http://127.0.0.1:8123/releases")?.port == 8123 && source("http://localhost:8123/releases") != nil
              && source("https://updates.example.com/shellstar.json") != nil
              && source("http://updates.example.com/releases") == nil && source("file:///etc/hosts") == nil
              && source("https://me:secret@example.com/releases") == nil && source("") == nil && source("releases") == nil,
              "SHELLSTAR_UPDATE_FEED names another list over https, or over http on this Mac only, and anything else means that nothing is asked")
        check(UpdateFeed.agent("1.0.0") == "Shellstar/1.0.0" && UpdateFeed.asset("1.0.1") == "Shellstar-1.0.1.dmg",
              "The request says Shellstar and its version, and the disk image is named as release.sh names it")

        // The notes, as GitHub has them in Markdown.
        let blocks = ReleaseNotes.blocks("## What's new\r\n\r\n- **Faster** start\n  of chats\n* A fix\n\nPlain `text` here\nand more.\n\n---\n1. First\n```\ncode\n```")
        func plain(_ block: ReleaseNotes.Block) -> String {
            switch block {
            case .heading(let text), .bullet(let text), .paragraph(let text): String(text.characters)
            case .numbered(let number, let text): number + " " + String(text.characters)
            }
        }
        check(blocks.map(plain) == ["What's new", "Faster start of chats", "A fix", "Plain text here and more.", "1. First", "code"]
              && blocks.first.map { if case .heading = $0 { true } else { false } } == true
              && blocks.dropFirst().prefix(2).allSatisfy { if case .bullet = $0 { true } else { false } }
              && blocks[1] == .bullet(ReleaseNotes.inline("**Faster** start of chats"))
              && ReleaseNotes.inline("**Faster** start").runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized },
              "Release notes keep their headings, bullets and paragraphs, with bold and code within a line")
        check(ReleaseNotes.blocks("").isEmpty && ReleaseNotes.blocks("Just a line").map(plain) == ["Just a line"],
              "Notes without Markdown are their own text")
        check(blocks[4] == .numbered("1.", ReleaseNotes.inline("First"))
              && ReleaseNotes.blocks("1. One\n2. Two\n   more\n12. Twelve") == [.numbered("1.", ReleaseNotes.inline("One")),
                                                                            .numbered("2.", ReleaseNotes.inline("Two more")),
                                                                            .numbered("12.", ReleaseNotes.inline("Twelve"))],
              "A numbered list keeps its numbers, with no bullet")
        let links = ReleaseNotes.inline("[page](https://github.com/x) [file](file:///etc/hosts) [share](smb://host/x) "
                                        + "[pane](x-apple.systempreferences:com.apple.Settings) [script](javascript:alert(1)) [plain](http://example.com)")
        check(links.runs.compactMap(\.link) == [URL(string: "https://github.com/x")!] && String(links.characters) == "page file share pane script plain",
              "Only a link to a web page over https can be clicked in the notes: one to a file, a share, a setting or a script is plain text")
        let started = Date()
        let long = ReleaseNotes.blocks(String(repeating: "- An item of the notes\n", count: 10_000))
        check(long.count < 1000 && long.last == .paragraph(AttributedString(ReleaseNotes.rest)) && long.dropLast().allSatisfy { plain($0) == "An item of the notes" }
              && Date().timeIntervalSince(started) < 5 && ReleaseNotes.blocks("- One").last == .bullet(ReleaseNotes.inline("One")),
              "Notes of 230,000 characters are cut at a line after 20,000, and say that the rest is on the release's page")
    }

    /// The app's own versions: what is one, how it is written and said, and their order.
    private static func updateVersions() {
        let order = ["0.9.0", "1.0.0-alpha.1", "1.0.0-alpha.2", "1.0.0-beta.1", "1.0.0-beta.2", "1.0.0-beta.10", "1.0.0-rc.1", "1.0.0-rc.2",
                     "1.0.0", "1.0.1-beta.1", "1.0.1", "1.1.0-rc.1", "1.1.0", "2.0.0"]
        let parsed = order.compactMap(AppVersion.init)
        check(parsed.count == order.count && parsed.map(\.description) == order && zip(parsed, parsed.dropFirst()).allSatisfy { $0 < $1 }
              && parsed.shuffled().sorted() == parsed && Set(parsed).count == parsed.count,
              "Versions are ordered as SemVer orders them: alpha before beta before release candidate before the final, each by its number, "
              + "and 1.0.0 before 1.0.1-beta.1")
        check(AppVersion.newer("1.0.0", than: "1.0.0-beta.1") && AppVersion.newer("1.0.0", than: "1.0.0-rc.3") && AppVersion.newer("1.0.0-beta.2", than: "1.0.0-beta.1")
              && AppVersion.newer("1.0.0-rc.1", than: "1.0.0-beta.9") && AppVersion.newer("1.0.1-alpha.1", than: "1.0.0")
              && !AppVersion.newer("1.0.0-beta.1", than: "1.0.0") && !AppVersion.newer("1.0.0-beta.1", than: "1.0.0-beta.1")
              && !AppVersion.newer("1.0.0-beta.1", than: "dev") && AppVersion("1.0.0-beta.1") == AppVersion("1.0.0-beta.1"),
              "The final version is newer than each of its prereleases, and a prerelease of the next one newer than it")
        let wrong = ["", "dev", "1", "1.0", "1.0.0.0", "01.0.0", "1.00.0", "v1.0.0", " 1.0.0", "1.0.0 ", "1.0.0-", "1.0.0-beta", "1.0.0-beta.0",
                     "1.0.0-beta.01", "1.0.0-Beta.1", "1.0.0-BETA.1", "1.0.0-preview.1", "1.0.0-beta.1.2", "1.0.0-beta-1", "1.0.0+7",
                     "1.0.0-rc.1+7", "1.0.0-beta.x", "-1.0.0", "1.0.123456789", "１.0.0"]
        check(wrong.allSatisfy { AppVersion($0) == nil }, "Anything else is no version: two or four numbers, a leading zero, another stage, "
              + "a stage without a number or with 0, capitals, build metadata, or digits that are not ASCII")
        check(AppVersion("1.0.0-beta.1")?.words == "1.0.0 beta 1" && AppVersion.words("1.0.0-alpha.2") == "1.0.0 alpha 2"
              && AppVersion.words("1.0.0-rc.1") == "1.0.0 RC 1" && AppVersion.words("1.0.0") == "1.0.0" && AppVersion.words("dev") == "dev"
              && AppVersion("1.2.3")?.isPrerelease == false && AppVersion("1.2.3-rc.4")?.isPrerelease == true,
              "A prerelease reads as words where the app shows it: 1.0.0 beta 1, 1.0.0 RC 1")
        check(AppVersion.aboutPanel("1.0.0-beta.1")[.applicationVersion] as? String == "1.0.0 beta 1"
              && AppVersion.aboutPanel("1.0.1")[.applicationVersion] as? String == "1.0.1",
              "About Shellstar says the version as Settings does: 1.0.0 beta 1, not 1.0.0-beta.1")
        let credits = AppVersion.aboutPanel("1.0.0")[.credits] as? NSAttributedString
        let swiftTerm = credits.flatMap { text in text.string.range(of: "SwiftTerm").map { NSRange($0, in: text.string) } }
        check(credits?.string == AppVersion.creditLines.joined(separator: "\n") && credits?.string.contains("under the MIT License") == true
              && credits?.string.contains("trademarks of their owners. Shellstar is not affiliated with them.") == true
              && swiftTerm.flatMap { credits?.attribute(.link, at: $0.location, effectiveRange: nil) as? URL }?.host == "github.com",
              "Its credits name SwiftTerm and its licence, with a link to it, and whose the harnesses' and engines' names are")
        check(HarnessVersion.newer("1.1", than: "1.0.9") && HarnessVersion.newer("1.0.0.1", than: "1.0") && !HarnessVersion.newer("1.0.1-rc", than: "1.0.0")
              && HarnessVersion.plain("2.1") && !HarnessVersion.plain("1.0.0-beta.1"),
              "A harness's version is still compared as before, apart from the app's own")
        check(UpdateFeed.asset("1.0.0-beta.1") == "Shellstar-1.0.0-beta.1.dmg" && UpdateFeed.agent("1.0.0-beta.1") == "Shellstar/1.0.0-beta.1",
              "A prerelease's disk image is Shellstar-1.0.0-beta.1.dmg, as release.sh names it, and the request names it as it is written")
    }

    /// Stable and Beta, and how the build that runs widens the setting.
    private static func updateChannels() {
        func release(_ version: String, flagged: Bool) -> UpdateRelease {
            UpdateRelease(version: version, notes: "", page: UpdateFeed.page, asset: URL(string: "https://example.com/Shellstar-\(version).dmg")!,
                          size: 100, digest: nil, prerelease: flagged)
        }
        /// What is offered from these releases, each "version" or "version!" where GitHub marks it as a pre-release.
        func offered(_ listed: [String], running: String, _ channel: UpdateChannel) -> String? {
            let releases = listed.map { $0.hasSuffix("!") ? release(String($0.dropLast()), flagged: true) : release($0, flagged: false) }
            return UpdateFeed.newest(in: releases, than: running, channel: channel)?.version
        }
        check(UpdateChannel.allCases == [.stable, .beta] && UpdateChannel.allCases.map(\.title) == ["Stable", "Beta"] && UpdateChannel.stable < .beta
              && UpdateChannel(rawValue: "beta") == .beta && UpdateChannel(rawValue: "release-candidate") == nil,
              "Two channels, Stable and Beta, in that order")
        check(UpdateChannel.stable.effective(running: "1.0.0") == .stable && UpdateChannel.beta.effective(running: "1.0.0") == .beta
              && ["1.0.0-alpha.1", "1.0.0-beta.1", "1.0.0-rc.1"].allSatisfy { UpdateChannel.stable.effective(running: $0) == .beta }
              && UpdateChannel.stable.effective(running: "dev") == .stable,
              "A final build follows the setting; an alpha, a beta or a release candidate follows Beta even on Stable")
        check(UpdateChannel.widening(.stable, running: "1.0.0-beta.1") == "This copy is a beta, so it gets beta versions too."
              && UpdateChannel.widening(.stable, running: "1.0.0-rc.2") == "This copy is a release candidate, so it gets beta versions too."
              && UpdateChannel.widening(.stable, running: "1.0.0-alpha.1") == "This copy is an alpha, so it gets beta versions too."
              && UpdateChannel.widening(.beta, running: "1.0.0-beta.1") == nil && UpdateChannel.widening(.stable, running: "1.0.0") == nil
              && UpdateChannel.widening(.stable, running: "dev") == nil,
              "Settings says when the copy that runs gets more than the setting, and why")

        // Each channel, with a final version, a release candidate and a beta running.
        let listed = ["1.0.0", "1.0.1-alpha.1!", "1.0.1-beta.1!", "1.0.1-beta.2!", "1.0.1-rc.1!"]
        check(offered(listed, running: "0.9.0", .stable) == "1.0.0" && offered(listed, running: "0.9.0", .beta) == "1.0.1-rc.1"
              && offered(listed, running: "1.0.0", .stable) == nil && offered(listed, running: "1.0.0", .beta) == "1.0.1-rc.1",
              "A final build gets final versions on Stable, and on Beta the newest of all, a release candidate here")
        check(offered(listed, running: "1.0.0-rc.1", .stable) == "1.0.1-rc.1" && offered(listed, running: "1.0.0-rc.1", .beta) == "1.0.1-rc.1"
              && offered(["1.0.0"], running: "1.0.0-rc.1", .stable) == "1.0.0" && offered(["1.0.0-beta.3!"], running: "1.0.0-rc.1", .stable) == nil,
              "A release candidate gets the next prerelease and the final on either channel, and never an earlier beta")
        check(offered(listed, running: "1.0.1-alpha.1", .stable) == "1.0.1-rc.1" && offered(listed, running: "1.0.1-beta.1", .beta) == "1.0.1-rc.1"
              && offered(listed, running: "1.0.1-rc.1", .stable) == nil,
              "An alpha or a beta gets the newest prerelease on either channel")

        // What the owner's betas come to.
        check(offered(["1.0.0-beta.2!"], running: "1.0.0-beta.1", .stable) == "1.0.0-beta.2"
              && offered(["1.0.0-beta.2!", "1.0.0"], running: "1.0.0-beta.1", .stable) == "1.0.0"
              && offered(["1.0.0-beta.2!", "1.0.0-rc.1!"], running: "1.0.0-beta.1", .stable) == "1.0.0-rc.1"
              && offered(["0.9.0", "1.0.0-beta.1!"], running: "1.0.0-beta.1", .stable) == nil,
              "A beta build on Stable still gets the next beta and the final, and nothing older")
        let betas = ["1.0.1-alpha.1!", "1.0.1-beta.1!", "1.0.1-rc.1!", "1.0.2-beta.1", "1.0.2-rc.1"]
        check(offered(betas, running: "1.0.0", .stable) == nil && offered(betas + ["1.0.1"], running: "1.0.0", .stable) == "1.0.1",
              "A final build on Stable is never offered an alpha, a beta or a release candidate, even one that GitHub does not mark as a pre-release")

        // GitHub's flag counts on Stable alone, where it passes over a release it marks; Beta goes by the tag.
        check(offered(["1.0.1!"], running: "1.0.0", .stable) == nil && offered(["1.0.1!"], running: "1.0.0", .beta) == "1.0.1"
              && offered(["1.0.1!"], running: "1.0.1-beta.1", .stable) == "1.0.1" && offered(["1.0.1-beta.1"], running: "1.0.0", .beta) == "1.0.1-beta.1"
              && offered(["1.0.1-beta.1!"], running: "1.0.0", .beta) == "1.0.1-beta.1",
              "A flag that disagrees with the tag passes a release over on Stable only; Beta and a beta build take it by its tag")
        check(offered(listed, running: "dev", .beta) == nil, "A build without a version is offered nothing on any channel")
    }

    private static func updateSchedule() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        check(UpdateSchedule.due(checked: nil, now: now, automatic: true)
              && !UpdateSchedule.due(checked: now.addingTimeInterval(-23 * 3600), now: now, automatic: true)
              && UpdateSchedule.due(checked: now.addingTimeInterval(-24 * 3600), now: now, automatic: true)
              && !UpdateSchedule.due(checked: nil, now: now, automatic: false)
              && !UpdateSchedule.due(checked: now.addingTimeInterval(1800), now: now, automatic: true)
              && UpdateSchedule.due(checked: now.addingTimeInterval(7200), now: now, automatic: true),
              "A check is due a day after GitHub last answered, at once when it never did or the clock went back, and never while it is off")
        let morning = Calendar.current.date(bySettingHour: 9, minute: 5, second: 0, of: now)!
        let evening = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: now)!
        let time = morning.formatted(date: .omitted, time: .shortened)
        check(SoftwareUpdate.when(morning, now: evening) == "today at " + time
              && SoftwareUpdate.when(morning.addingTimeInterval(-86400), now: evening) == "yesterday at " + time
              && SoftwareUpdate.when(morning.addingTimeInterval(-5 * 86400), now: evening).hasPrefix("on "),
              "When it last checked reads today at, yesterday at, or a date")
    }

    private static func updateStore(_ root: URL) throws {
        let store = Store(root.appendingPathComponent("store"))
        check(store.appUpdates && store.appUpdateRecord() == AppUpdateRecord(), "Out of the box the app checks for updates, and has no record of a check")
        let before = store.signature
        try store.setAppUpdates(false)
        let off = store.signature
        check(!store.appUpdates && (try? String(contentsOf: store.file(Store.appUpdates), encoding: .utf8)) == "off\n" && off != before,
              "Turned off, app-updates says off, and the window sees the change as it sees the other switches")
        try store.setAppUpdates(true)
        check(store.appUpdates && (try? String(contentsOf: store.file(Store.appUpdates), encoding: .utf8)) == "on\n", "And on again")
        let on = store.signature
        try store.note(appChecked: 1_800_000_000)
        try store.skip(appVersion: "1.0.1")
        check(store.appUpdateRecord() == AppUpdateRecord(checked: 1_800_000_000, skipped: "1.0.1") && store.signature == on,
              "When GitHub answered and the skipped version are kept in app-update.json, which the window does not watch")
        try store.skip(appVersion: "1.0.1-beta.2")
        check(store.appUpdateRecord().skipped == "1.0.1-beta.2", "A beta can be skipped as well")
        try store.skip(appVersion: nil)
        check(store.appUpdateRecord() == AppUpdateRecord(checked: 1_800_000_000, skipped: nil), "A skip can be taken back")
        check((try? store.skip(appVersion: "1.0.1-beta")) == nil && (try? store.skip(appVersion: "1.1")) == nil && (try? store.note(appChecked: 0)) == nil,
              "Only a version of the app is skipped, and only a real time is noted")

        // The channel.
        check(store.updateChannel == .stable && !fm.fileExists(atPath: store.file(Store.updateChannel).path), "Out of the box the channel is Stable")
        let stable = store.signature
        try store.setUpdateChannel(.beta)
        check(store.updateChannel == .beta && (try? String(contentsOf: store.file(Store.updateChannel), encoding: .utf8)) == "beta\n"
              && store.signature != stable && Store(store.dir).updateChannel == .beta,
              "Beta is kept in update-channel, which the window watches as it does the other choices, and read again as it was")
        try Data("release-candidate\n".utf8).write(to: store.file(Store.updateChannel))
        check(store.updateChannel == .stable, "A channel the app does not know is Stable")
        try store.setUpdateChannel(.stable)
        try Data(#"{"checked":-5,"skipped":"1.0.1\" or 1"}"#.utf8).write(to: store.file(Store.appUpdate))
        check(store.appUpdateRecord() == AppUpdateRecord(), "A record with values the app could not have written counts as none")
        try Data("not json".utf8).write(to: store.file(Store.appUpdate))
        check(store.appUpdateRecord() == AppUpdateRecord(), "And so does one that cannot be read")
    }

    // MARK: Whose signature an update needs

    private static func updateTrust(_ root: URL) {
        let id = "io.github.scorpio3310.shellstar"
        let developer = UpdateIdentity(identifier: id, team: "ABCDE12345"), adhoc = UpdateIdentity(identifier: id, team: nil)
        let developerID = "certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"ABCDE12345\""
        let required = "anchor apple generic and identifier \"\(id)\" and \(developerID) and notarized"
        check(UpdateTrust.developer.requirement(for: developer) == required && UpdateTrust.adhoc.requirement(for: developer) == required,
              "A copy signed with a Developer ID takes only an app with its identifier, signed with a Developer ID of its team and notarized, whatever the test switch says")
        let wrapping = "anchor apple generic and \(developerID) and notarized"
        check(UpdateTrust.developer.imageRequirement(for: developer) == wrapping && UpdateTrust.adhoc.imageRequirement(for: developer) == wrapping,
              "and only a disk image signed with that Developer ID and notarized")
        var compiled: SecRequirement?
        check([required, wrapping, "always"].allSatisfy { SecRequirementCreateWithString($0 as CFString, [], &compiled) == errSecSuccess },
              "macOS reads each requirement")
        check(UpdateTrust.developer.requirement(for: adhoc) == nil && UpdateTrust.developer.requirement(for: nil) == nil
              && UpdateTrust.developer.imageRequirement(for: adhoc) == nil
              && UpdateTrust.adhoc.requirement(for: adhoc) == "identifier \"\(id)\"" && UpdateTrust.adhoc.imageRequirement(for: adhoc) == "always",
              "A copy signed for this Mac alone takes no update, unless the test switch lets it take one with its identifier, from any signed image")
        check(UpdateTrust.adhoc.requirement(for: UpdateIdentity(identifier: "a\" or anchor apple", team: nil)) == nil
              && UpdateTrust.developer.requirement(for: UpdateIdentity(identifier: id, team: "abc\" or 1")) == nil
              && UpdateTrust.developer.requirement(for: UpdateIdentity(identifier: "", team: "ABCDE12345")) == nil
              && UpdateTrust.developer.imageRequirement(for: UpdateIdentity(identifier: id, team: "abc\" or 1")) == nil,
              "An identifier or team that could change the requirement makes none")
        check(UpdateTrust([:]) == .developer && UpdateTrust(["SHELLSTAR_UPDATE_TRUST": "adhoc"]) == .adhoc
              && UpdateTrust(["SHELLSTAR_UPDATE_TRUST": "yes"]) == .developer, "Only SHELLSTAR_UPDATE_TRUST=adhoc changes whom an update must come from")
        // The checks are a program built here, signed for this Mac alone, as a copy from ./build-app.sh is.
        let running = UpdateIdentity.running()
        let here = UpdateSetup(feed: UpdateFeed.standard, identity: running, trust: .developer, app: root, log: UpdateLog(url: nil))
        check(running != nil && running?.team == nil && UpdatePlace.of(here) == .unsigned && !UpdatePlace.unsigned.reason.isEmpty,
              "A copy built on this Mac has no team, so it can find an update but not install one")
    }

    // MARK: The daily check, with a stand-in for GitHub's answer

    private static func updateChecks(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("checks"))
        let updates = SoftwareUpdate(store: store, running: "1.0.0")
        let answer = Shared<UpdateCheck>(.none), asked = Shared(0), told = Shared<[String]>([]), held = Shared(false)
        let channels = Shared<[UpdateChannel]>([])
        updates.fetch = { _, running, channel in
            asked.update { $0 += 1 }
            told.update { $0.append(running) }
            channels.update { $0.append(channel) }
            while held.get() { try? await Task.sleep(for: .milliseconds(5)) }
            return answer.get()
        }
        updates.setup = UpdateSetup(feed: URL(string: "http://127.0.0.1:1/releases")!, identity: UpdateIdentity(identifier: updateIdentifier, team: nil),
                                    trust: .adhoc, app: root.appendingPathComponent("Checks/Shellstar.app"), log: UpdateLog(url: nil))
        var shown = 0, announced: [String] = [], dismissed = 0
        updates.show = { shown += 1 }
        updates.announce = { announced.append($0.version) }
        updates.dismiss = { dismissed += 1 }
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        updates.clock = { clock }
        func release(_ version: String) -> UpdateRelease {
            UpdateRelease(version: version, notes: "Fixes", page: UpdateFeed.page, asset: URL(string: "https://example.com/Shellstar-\(version).dmg")!,
                          size: 100, digest: nil)
        }

        updates.reload()
        updates.held = true
        await updates.tick()
        check(asked.get() == 0 && updates.checked == nil && updates.phase == .idle,
              "On a first start the daily look waits: GitHub is asked nothing before the first project is opened")
        updates.held = false
        await updates.tick()
        await updates.settled()
        check(asked.get() == 1 && told.get() == ["1.0.0"] && updates.phase == .current && updates.checked == clock
              && store.appUpdateRecord().checked == 1_800_000_000
              && updates.line == "Shellstar is up to date. Checked \(SoftwareUpdate.when(clock, now: clock)).",
              "The first look asks GitHub at once, says that Shellstar is up to date, and notes when")
        await updates.tick()
        check(asked.get() == 1, "The next look within a day asks nothing")
        clock += 25 * 3600
        answer.set(.found(release("1.0.1")))
        await updates.tick()
        check(asked.get() == 2 && updates.release == release("1.0.1") && announced == ["1.0.1"] && shown == 0
              && updates.line == "Version 1.0.1 is available.",
              "A day later it finds a new version and announces it, without showing a window")
        clock += 25 * 3600
        await updates.tick()
        check(asked.get() == 3 && announced == ["1.0.1"], "A version is announced once while the app runs")
        updates.skip()
        await updates.settled()
        check(dismissed == 1 && store.appUpdateRecord().skipped == "1.0.1", "Skip This Version closes the window and is remembered")
        check(updates.releaseSkipped && updates.line == "You skipped version 1.0.1.", "Settings says that the version was skipped")

        // The next start: the skipped version is not announced, a newer one is, and asking always shows.
        let next = SoftwareUpdate(store: store, running: "1.0.0")
        next.fetch = updates.fetch
        next.setup = updates.setup
        var nextAnnounced: [String] = [], nextShown = 0
        next.announce = { nextAnnounced.append($0.version) }
        next.show = { nextShown += 1 }
        next.reload()
        check(next.checked == clock, "The next start knows when GitHub last answered")
        await next.check(manual: false)
        check(next.release?.version == "1.0.1" && nextAnnounced.isEmpty, "A skipped version is not announced again")
        await next.check(manual: true)
        check(nextShown == 1 && nextAnnounced.isEmpty && next.releaseSkipped, "Asked for, a skipped version shows all the same, and is said to be skipped")
        answer.set(.found(release("1.0.2")))
        await next.check(manual: false)
        check(nextAnnounced == ["1.0.2"] && !next.releaseSkipped, "A version newer than the skipped one is announced")
        answer.set(.found(release("1.0.1")))
        await next.check(manual: true)
        next.later()
        await next.settled()
        check(store.appUpdateRecord().skipped == nil && next.skipped == nil && !next.releaseSkipped && next.line == "Version 1.0.1 is available.",
              "Later in the window that shows a skipped version takes the skip back")
        await next.check(manual: false)
        check(nextAnnounced == ["1.0.2", "1.0.1"], "and the version is announced again")

        // A look that fails.
        let before = updates.phase
        answer.set(.failed(.unreachable))
        clock += 25 * 3600
        await updates.tick()
        check(asked.get() == 9 && updates.phase == before && announced == ["1.0.1"], "A daily look that finds no network says nothing and keeps what it knew")
        await updates.check(manual: true)
        check(updates.phase == .failed("Could not reach GitHub. Try again later.") && updates.line == "Could not reach GitHub. Try again later.",
              "Asked for, it says that GitHub could not be reached")
        answer.set(.failed(.refused(403)))
        await updates.check(manual: true)
        check(updates.line == "GitHub turned the request away. Try again later.", "And that GitHub turned it away")
        answer.set(.none)
        updates.automatic = false
        clock += 25 * 3600
        await updates.tick()
        check(asked.get() == 11, "Turned off, the daily look asks nothing")
        await updates.check(manual: true)
        check(asked.get() == 12 && updates.phase == .current, "Check Now asks whether or not the daily look is on")
        var nowhere = updates.setup
        nowhere.feed = nil
        updates.setup = nowhere
        await updates.check(manual: false)
        check(asked.get() == 12 && updates.phase == .current, "Where SHELLSTAR_UPDATE_FEED names nothing that may be asked, the daily look asks nothing")
        await updates.check(manual: true)
        check(asked.get() == 12 && updates.line == UpdateProblem.nowhere.text, "And Check Now says why")
        nowhere.feed = URL(string: "http://127.0.0.1:1/releases")
        updates.setup = nowhere
        held.set(true)
        answer.set(.found(release("1.0.3")))
        let showing = shown
        let asking = Task { await updates.check(manual: true) }
        while updates.phase != .checking { try await Task.sleep(for: .milliseconds(5)) }
        updates.later()
        held.set(false)
        await asking.value
        check(updates.release?.version == "1.0.3" && shown == showing, "A window closed while GitHub is asked stays closed when the answer comes")
        // The channel counts from the next check: Check Now asks with it at once.
        check(!channels.get().isEmpty && channels.get().allSatisfy { $0 == .stable }, "Out of the box every check asks for Stable")
        updates.channel = .beta
        answer.set(.found(release("1.0.4-beta.1")))
        await updates.check(manual: true)
        check(channels.get().last == .beta && updates.release?.version == "1.0.4-beta.1" && updates.line == "Version 1.0.4 beta 1 is available.",
              "Check Now asks with the channel chosen, at once, and Settings says a beta in words")
        updates.channel = .stable
        check(updates.release == nil && updates.phase == .idle && updates.line?.hasPrefix("Last checked") == true,
              "A beta that Beta found is taken back once Stable is chosen again, so that Settings offers Check Now and Install installs no beta")
        updates.channel = .beta
        answer.set(.found(release("1.0.5")))
        await updates.check(manual: true)
        updates.channel = .stable
        check(updates.release?.version == "1.0.5", "A final version found on Beta stays offered on Stable")

        // The switch in Settings, through the window's state.
        let picker = PickerState(store: Store(root.appendingPathComponent("switch")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        picker.reload()
        check(picker.updates.automatic, "The window starts with the daily look on")
        picker.setAutomaticUpdates(false)
        await picker.settled()
        picker.reload()
        check(!picker.updates.automatic && !picker.store.appUpdates
              && (try? String(contentsOf: picker.store.file(Store.appUpdates), encoding: .utf8)) == "off\n",
              "Turned off in Settings, it is off in app-updates, and stays off when the files are read again")
        try picker.store.setAppUpdates(true)
        picker.reload()
        check(picker.updates.automatic, "Turned on in the file, as by another copy, the window follows")
        check(picker.updates.channel == .stable, "The window starts on Stable")
        picker.setUpdateChannel(.beta)
        await picker.settled()
        let relaunched = PickerState(store: Store(picker.store.dir), handoff: { _ in }, chats: { _ in [] },
                                     fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        relaunched.reload()
        check(picker.store.updateChannel == .beta && relaunched.updates.channel == .beta,
              "Beta chosen in Settings is kept in update-channel, and is the channel after a relaunch")
        try picker.store.setUpdateChannel(.stable)
        picker.reload()
        check(picker.updates.channel == .stable, "Changed in the file, as by another copy, the window follows")
    }

    // MARK: Asking GitHub, over a loopback port

    private static func updateRequests(_ server: ReleaseServer) async throws {
        let list = Data(#"""
        [{"tag_name":"v1.0.1","draft":false,"prerelease":false,"body":"Fixes","html_url":"https://github.com/Scorpio3310/shellstar/releases/tag/v1.0.1",
          "assets":[{"name":"Shellstar-1.0.1.dmg","size":1000,"browser_download_url":"\#(server.url("/Shellstar-1.0.1.dmg").absoluteString)"}]}]
        """#.utf8)
        server.answer("/releases?per_page=20", .init(body: list))
        let feed = server.url("/releases?per_page=20")
        let found = await UpdateFeed.ask(feed, running: "1.0.0")
        let request = server.asked.withLock { $0.last }
        check(found == .found(UpdateRelease(version: "1.0.1", notes: "Fixes", page: URL(string: "https://github.com/Scorpio3310/shellstar/releases/tag/v1.0.1")!,
                                            asset: server.url("/Shellstar-1.0.1.dmg"), size: 1000, digest: nil)),
              "The list is asked for and read, and its release found")
        let headers = request?.headers ?? [:]
        check(request?.line == "GET /releases?per_page=20" && headers["user-agent"] == "Shellstar/1.0.0" && headers["accept"] == "application/vnd.github+json"
              && headers["accept-language"] == "en" && headers["authorization"] == nil && headers["cookie"] == nil
              && Set(headers.keys).isSubset(of: ["host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "priority"]),
              "The request names Shellstar and its version, and nothing else: no key, no cookie, not the person's language")
        let current = await UpdateFeed.ask(feed, running: "1.0.1")
        check(current == .none, "With that version running, there is nothing newer")

        // Betas as GitHub lists them: marked as pre-releases, each with its own disk image.
        func entry(_ tag: String, prerelease: Bool, draft: Bool = false, asset: String? = nil) -> String {
            let version = String(tag.dropFirst()), name = asset ?? "Shellstar-\(version).dmg"
            return #"{"tag_name":"\#(tag)","draft":\#(draft),"prerelease":\#(prerelease),"body":"Notes of \#(version)","#
                + #""assets":[{"name":"\#(name)","size":1000,"browser_download_url":"\#(server.url("/" + name).absoluteString)"}]}"#
        }
        let betas = [entry("v1.0.1-beta.1", prerelease: true, draft: true), entry("v1.0.0-beta.3", prerelease: true, asset: "Shellstar-1.0.0-beta.3.zip"),
                     entry("v1.0.0-beta.2", prerelease: true)]
        server.answer("/betas", .init(body: Data(("[" + betas.joined(separator: ",") + "]").utf8)))
        server.answer("/final", .init(body: Data(("[" + (betas + [entry("v1.0.0", prerelease: false)]).joined(separator: ",") + "]").utf8)))
        func offered(_ check: UpdateCheck) -> String? { if case .found(let release) = check { release.version } else { nil } }
        let nextBeta = await UpdateFeed.ask(server.url("/betas"), running: "1.0.0-beta.1")
        let named = server.asked.withLock { $0.last?.headers["user-agent"] }
        let finalForBeta = await UpdateFeed.ask(server.url("/final"), running: "1.0.0-beta.1")
        let nothingForFinal = await UpdateFeed.ask(server.url("/betas"), running: "0.9.0")
        let finalForFinal = await UpdateFeed.ask(server.url("/final"), running: "0.9.0")
        let betaOnBeta = await UpdateFeed.ask(server.url("/betas"), running: "0.9.0", channel: .beta)
        check(offered(nextBeta) == "1.0.0-beta.2" && named == "Shellstar/1.0.0-beta.1" && offered(finalForBeta) == "1.0.0"
              && { if case .found(let release) = nextBeta { release.asset == server.url("/Shellstar-1.0.0-beta.2.dmg") && release.prerelease } else { false } }(),
              "A beta build asks with its version and gets the next beta, Shellstar-1.0.0-beta.2.dmg, and then the final; a draft or a beta without its disk image is passed over")
        check(nothingForFinal == .none && offered(finalForFinal) == "1.0.0" && offered(betaOnBeta) == "1.0.0-beta.2",
              "A final build on Stable gets the final and never a beta from the same list; on Beta it gets the beta")
        let hidden = await UpdateFeed.ask(server.url("/private"), running: "1.0.0")
        check(hidden == .none,
              "A repository GitHub does not show answers 404, which is nothing new, not a problem")
        server.answer("/broken", .init(status: 500, body: Data("{}".utf8)))
        server.answer("/limit", .init(status: 403, body: Data(#"{"message":"API rate limit exceeded"}"#.utf8)))
        server.answer("/garbled", .init(body: Data("{\"tag_name\":".utf8)))
        server.answer("/moved", .init(status: 307, location: server.url("/releases?per_page=20").absoluteString))
        server.answer("/slow", .init(body: list, delay: 3))
        let broken = await UpdateFeed.ask(server.url("/broken"), running: "1.0.0")
        let limited = await UpdateFeed.ask(server.url("/limit"), running: "1.0.0")
        let garbled = await UpdateFeed.ask(server.url("/garbled"), running: "1.0.0")
        check(broken == .failed(.refused(500)) && limited == .failed(.refused(403)) && garbled == .failed(.unreadable),
              "An error, a refusal and an answer that cannot be read are problems")
        let asked = server.requests.count
        let moved = await UpdateFeed.ask(server.url("/moved"), running: "1.0.0")
        check(moved == .failed(.refused(307)) && server.requests.count == asked + 1,
              "The list is never asked for somewhere else than where it was named")
        let slow = await UpdateFeed.ask(server.url("/slow"), running: "1.0.0", timeout: 1)
        let nobody = await UpdateFeed.ask(URL(string: "http://127.0.0.1:1/releases")!, running: "1.0.0")
        check(slow == .failed(.unreachable) && nobody == .failed(.unreachable),
              "No answer in time, or nobody there, is a network that could not be reached")
    }

    // MARK: A real disk image, downloaded, checked and staged

    struct UpdateImages {
        /// An image with Shellstar.app 1.0.1 of the test identifier, as release.sh makes one, with its size and digest.
        let good: URL, size: Int64, digest: String
        /// The same with another identifier, with version 1.0.2, and with no app.
        let other: URL, ahead: URL, empty: URL
        /// The good one without a signature of its own, and with one byte changed after it was signed.
        let unsigned: URL, broken: URL
    }

    /// A tiny app as release.sh puts one in a disk image: an executable, an Info.plist, signed for this Mac alone.
    /// It runs nothing and is never opened.
    static func tinyApp(_ app: URL, identifier: String = updateIdentifier, version: String) throws {
        let folder = app.appendingPathComponent("Contents/MacOS")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // The bytes only: a copy would bring the system's extended attributes along, which a signature does not allow.
        let program = folder.appendingPathComponent("Tiny")
        try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true")).write(to: program)
        chmod(program.path, 0o755)
        let info: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version, "CFBundleVersion": "1",
                                   "CFBundleExecutable": "Tiny", "CFBundlePackageType": "APPL", "CFBundleName": "Shellstar", "LSBackgroundOnly": true]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let signed = UpdateInstaller.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path], within: .seconds(60))
        check(signed?.status == 0, "A tiny app \(identifier) \(version) is made and signed for this Mac" + (signed.map { $0.status == 0 ? "" : ": " + $0.errors } ?? ""))
    }
    /// A disk image as release.sh makes one: the app as Shellstar.app beside a link to Applications, and the image
    /// signed, here for this Mac alone.
    static func diskImage(of app: URL?, at image: URL, signed: Bool = true) throws {
        let stage = image.deletingLastPathComponent().appendingPathComponent("stage-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        if let app { check(UpdateInstaller.run("/usr/bin/ditto", [app.path, stage.appendingPathComponent("Shellstar.app").path], within: .seconds(60))?.status == 0, "The app goes into the image") }
        try fm.createSymbolicLink(atPath: stage.appendingPathComponent("Applications").path, withDestinationPath: "/Applications")
        let made = UpdateInstaller.run("/usr/bin/hdiutil", ["create", "-volname", "Shellstar", "-srcfolder", stage.path, "-ov", "-format", "UDZO", image.path],
                                       within: .seconds(180))
        check(made?.status == 0 && fm.fileExists(atPath: image.path), "A disk image is made" + (made.map { $0.status == 0 ? "" : ": " + $0.errors } ?? ""))
        if signed {
            let signing = UpdateInstaller.run("/usr/bin/codesign", ["--force", "--sign", "-", image.path], within: .seconds(60))
            check(signing?.status == 0, "and signed" + (signing.map { $0.status == 0 ? "" : ": " + $0.errors } ?? ""))
        }
    }

    private static func updateImages(_ root: URL) throws -> UpdateImages {
        let apps = root.appendingPathComponent("apps"), images = root.appendingPathComponent("images")
        try fm.createDirectory(at: images, withIntermediateDirectories: true)
        let good = apps.appendingPathComponent("good/Shellstar.app"), other = apps.appendingPathComponent("other/Shellstar.app")
        let ahead = apps.appendingPathComponent("ahead/Shellstar.app")
        try tinyApp(good, version: "1.0.1")
        try tinyApp(other, identifier: "com.example.other", version: "1.0.1")
        try tinyApp(ahead, version: "1.0.2")
        let made = UpdateImages(good: images.appendingPathComponent("Shellstar-1.0.1.dmg"), size: 0, digest: "",
                                other: images.appendingPathComponent("other.dmg"), ahead: images.appendingPathComponent("ahead.dmg"),
                                empty: images.appendingPathComponent("empty.dmg"), unsigned: images.appendingPathComponent("unsigned.dmg"),
                                broken: images.appendingPathComponent("broken.dmg"))
        try diskImage(of: good, at: made.good)
        try diskImage(of: other, at: made.other)
        try diskImage(of: ahead, at: made.ahead)
        try diskImage(of: nil, at: made.empty)
        try diskImage(of: good, at: made.unsigned, signed: false)
        // One byte of the compressed data, which the signature covers, changed after signing.
        var bytes = try Data(contentsOf: made.good)
        bytes[bytes.count / 3] ^= 0xFF
        try bytes.write(to: made.broken)
        let size = ((try fm.attributesOfItem(atPath: made.good.path))[.size] as? NSNumber)?.int64Value ?? 0
        return UpdateImages(good: made.good, size: size, digest: try UpdateInstaller.sha256(of: made.good),
                            other: made.other, ahead: made.ahead, empty: made.empty, unsigned: made.unsigned, broken: made.broken)
    }

    static func version(of app: URL) -> String? { UpdateInstaller.info(app)?["CFBundleShortVersionString"] as? String }
    /// A path as the kernel sees it, with every link followed, as the worker uses it.
    static func real(_ url: URL) -> URL { UpdateInstaller.real(url.path).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? url }
    /// Whether macOS has a disk image attached, by its path.
    static func attached(_ image: URL) -> Bool { !UpdateInstaller.devices(of: image).isEmpty }
    static func device(_ url: URL) -> dev_t {
        var info = stat()
        return stat(url.path, &info) == 0 ? info.st_dev : 0
    }
    /// The folders the updater makes for its downloads in the temporary folder.
    static func downloads() -> Set<String> {
        Set(((try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? [])
            .filter { $0.hasPrefix(UpdateInstaller.mark) })
    }

    private static func updateInstall(_ root: URL, _ server: ReleaseServer, _ images: UpdateImages) async throws {
        for (path, image) in [("/Shellstar-1.0.1.dmg", images.good), ("/other.dmg", images.other), ("/ahead.dmg", images.ahead), ("/empty.dmg", images.empty),
                              ("/unsigned.dmg", images.unsigned), ("/broken.dmg", images.broken)] {
            server.answer(path, .init(body: try Data(contentsOf: image), type: "application/octet-stream"))
        }
        server.answer("/via", .init(status: 302, location: server.url("/Shellstar-1.0.1.dmg").absoluteString))
        server.answer("/away", .init(status: 302, location: "http://example.com/Shellstar-1.0.1.dmg"))
        server.answer("/slow.dmg", .init(body: try Data(contentsOf: images.good), type: "application/octet-stream", delay: 5))
        let installed = root.appendingPathComponent("Applications/Shellstar.app")
        try tinyApp(installed, version: "1.0.0")
        let log = root.appendingPathComponent("Update.log")
        let setup = UpdateSetup(feed: server.url("/releases?per_page=20"), identity: UpdateIdentity(identifier: updateIdentifier, team: nil),
                                trust: .adhoc, app: installed, log: UpdateLog(url: log))
        func release(_ path: String, version: String = "1.0.1", size: Int64? = nil, digest: String? = nil) -> UpdateRelease {
            UpdateRelease(version: version, notes: "", page: UpdateFeed.page, asset: server.url(path), size: size, digest: digest)
        }
        func failure(_ release: UpdateRelease, _ setup: UpdateSetup, running: String = "1.0.0") async -> Error? {
            do {
                let handOff = try await UpdateInstaller.prepare(release, setup: setup, running: running, progress: { _, _ in }, verifying: {})
                UpdateInstaller.discard(handOff)
                return nil
            } catch { return error }
        }
        let leftovers = downloads()

        // Where an app can replace itself.
        check(UpdatePlace.of(setup) == .installable, "An app in a folder of the person's own can replace itself")
        let moved = root.appendingPathComponent("AppTranslocation/0A1B/d/Shellstar.app")
        try fm.createDirectory(at: moved, withIntermediateDirectories: true)
        let locked = root.appendingPathComponent("Locked/Shellstar.app")
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)
        chmod(locked.deletingLastPathComponent().path, 0o555)
        defer { chmod(locked.deletingLastPathComponent().path, 0o755) }
        func place(_ app: URL, trust: UpdateTrust = .adhoc) -> UpdatePlace {
            var other = setup
            other.app = app
            other.trust = trust
            return UpdatePlace.of(other)
        }
        check(place(moved) == .translocated && place(locked) == .locked && place(root.appendingPathComponent("Gone/Shellstar.app")) == .unknown
              && place(installed, trust: .developer) == .unsigned,
              "It cannot where macOS runs it from a copy, in a folder the person cannot change, where it is not, or when it was built here")
        let mount = root.appendingPathComponent("mounted")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        let mounted = try UpdateInstaller.attach(images.good, under: mount)
        let onImage = mounted.volumes.first.map { place($0.appendingPathComponent("Shellstar.app")) }
        check(mounted.volumes.count == 1 && !UpdateInstaller.mounts(under: mount).isEmpty && mounted.devices.allSatisfy { $0.hasPrefix("/dev/disk") }
              && mounted.devices.count >= 2, "An image is attached under the folder it is given, and hdiutil names its disks and its one volume")
        UpdateInstaller.detach(mounted.devices)
        check(onImage == .readOnly && UpdateInstaller.mounts(under: mount).isEmpty && !attached(images.good), "Nor from the disk image it came on")

        // Whatever hdiutil makes of an image, every disk of it goes again.
        check(UpdateInstaller.disk("/dev/disk7s1") == "/dev/disk7" && UpdateInstaller.disk("/dev/disk12") == "/dev/disk12"
              && UpdateInstaller.disk("/dev/disk3s2s1") == "/dev/disk3" && UpdateInstaller.disk("/dev/disks1") == nil
              && UpdateInstaller.disk("/dev/disk7 -force") == nil && UpdateInstaller.disk("/tmp/disk1") == nil, "A device stands for its whole disk")
        let two = try PropertyListSerialization.data(fromPropertyList: ["system-entities": [
            ["dev-entry": "/dev/disk20", "content-hint": "GUID_partition_scheme"],
            ["dev-entry": "/dev/disk20s1", "mount-point": "/tmp/a/One"], ["dev-entry": "/dev/disk20s2", "mount-point": "/tmp/a/Two"],
            ["dev-entry": "-quiet"]]], format: .xml, options: 0)
        check(UpdateInstaller.entities(two) == UpdateInstaller.Attached(devices: ["/dev/disk20", "/dev/disk20s1", "/dev/disk20s2"],
                                                                        volumes: [URL(fileURLWithPath: "/tmp/a/One", isDirectory: true),
                                                                                  URL(fileURLWithPath: "/tmp/a/Two", isDirectory: true)])
              && UpdateInstaller.entities(Data("not a list".utf8)) == UpdateInstaller.Attached(),
              "Each disk and each volume of an image is read from hdiutil's list, and nothing from a list that cannot be read")
        // As after a timeout, when hdiutil said nothing: macOS's own list still has the image's disks.
        let bare = UpdateInstaller.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountroot", mount.path, images.good.path],
                                        within: .seconds(180))
        let left = UpdateInstaller.devices(of: images.good)
        UpdateInstaller.detach(left)
        check(bare?.status == 0 && !left.isEmpty && !attached(images.good) && UpdateInstaller.mounts(under: mount).isEmpty,
              "The disks of an image that is still attached are found by its path, and detached")
        // A disk detached once is not detached again on the way out: its number may be another image's by then.
        let first = try UpdateInstaller.attach(images.good, under: mount)
        UpdateInstaller.detach(first.devices)
        let second = try UpdateInstaller.attach(images.other, under: mount)
        UpdateInstaller.detachLeft(of: images.good)
        let kept = attached(images.other)
        UpdateInstaller.detach(second.devices)
        check(kept && !attached(images.other) && !attached(images.good) && UpdateInstaller.mounts(under: mount).isEmpty,
              "On the way out only what macOS still lists for the image is detached, never a disk that has since become another's")
        check([UpdatePlace.translocated, .locked, .readOnly, .unknown, .unsigned].allSatisfy { !$0.installable && $0.reason.hasSuffix(".") }
              && UpdatePlace.installable.installable, "Each place that cannot be updated says why")

        // The release as it should be.
        let progress = Shared<[Int64]>([]), checking = Shared(false)
        let handOff = try await UpdateInstaller.prepare(release("/Shellstar-1.0.1.dmg", size: images.size, digest: images.digest), setup: setup,
                                                        running: "1.0.0", progress: { received, _ in progress.update { $0.append(received) } },
                                                        verifying: { checking.set(true) })
        let staged = handOff.staged
        check(handOff.installed == installed && staged.lastPathComponent == "Shellstar.app" && version(of: staged) == "1.0.1"
              && staged.deletingLastPathComponent() != installed.deletingLastPathComponent() && device(staged) == device(installed)
              && UpdateInstaller.verify(staged, requirement: "identifier \"\(updateIdentifier)\"") == nil,
              "The new app is downloaded, checked and put beside the installed one, on the same volume, still signed")
        check(progress.get().last == images.size && checking.get() && version(of: installed) == "1.0.0",
              "The download says how far it is, the checks come after it, and the installed app is not touched yet")
        let attached = UpdateInstaller.run("/usr/bin/hdiutil", ["info"], within: .seconds(30))?.output ?? ""
        check(downloads().isSubset(of: leftovers) && !attached.contains(UpdateInstaller.mark),
              "The disk image is detached and the download is gone")
        check(server.asked.withLock { $0.last?.headers["user-agent"] } == "Shellstar/1.0.0", "The download names Shellstar and its version as well")

        // A loopback redirect is followed, as GitHub's to its storage is.
        let via = try await UpdateInstaller.prepare(release("/via", size: images.size, digest: images.digest), setup: setup, running: "1.0.0",
                                                    progress: { _, _ in }, verifying: {})
        check(version(of: via.staged) == "1.0.1", "A redirect to the file is followed")
        UpdateInstaller.discard(via)
        check(!fm.fileExists(atPath: via.staged.deletingLastPathComponent().path), "A new app that is not installed goes, with its folder")

        // A beta build takes the final version it leads to; a build past it does not.
        let final = try await UpdateInstaller.prepare(release("/Shellstar-1.0.1.dmg", size: images.size, digest: images.digest), setup: setup,
                                                      running: "1.0.1-beta.2", progress: { _, _ in }, verifying: {})
        check(version(of: final.staged) == "1.0.1" && device(final.staged) == device(installed),
              "A beta build of 1.0.1 downloads, checks and stages the final 1.0.1, which is newer than each of its betas")
        UpdateInstaller.discard(final)
        let past = await failure(release("/Shellstar-1.0.1.dmg"), setup, running: "1.0.2-alpha.1")
        check(past as? UpdateFailure == .older, "A prerelease of a later version does not take it")
        let beta = root.appendingPathComponent("beta/Shellstar.app")
        try tinyApp(beta, version: "1.0.1-beta.2")
        func checked(_ named: String, running: String) -> UpdateFailure? {
            do {
                try UpdateInstaller.check(beta, version: named, running: running, identifier: updateIdentifier, requirement: "identifier \"\(updateIdentifier)\"")
                return nil
            } catch { return error as? UpdateFailure ?? .copy }
        }
        check(checked("1.0.1-beta.2", running: "1.0.1-beta.1") == nil && checked("1.0.1-beta.2", running: "1.0.1-alpha.3") == nil
              && checked("1.0.1-beta.2", running: "1.0.0") == nil,
              "The install check takes a beta that is newer by SemVer's order: after an earlier beta, an alpha, or the final before it")
        check(checked("1.0.1-beta.2", running: "1.0.1-beta.2") == .older && checked("1.0.1-beta.2", running: "1.0.1-rc.1") == .older
              && checked("1.0.1-beta.2", running: "1.0.1") == .older && checked("1.0.1-beta.2", running: "dev") == .older
              && checked("1.0.1", running: "1.0.0") == .version("1.0.1-beta.2"),
              "and refuses one that is not newer, or that is not the version GitHub named")
        check(UpdateFailure.version("1.0.1-beta.2").text == "The app in the disk image is version 1.0.1 beta 2, not the one GitHub named.",
              "The refusal says the version in words")

        // What is refused.
        let zeros = String(repeating: "0", count: 64)
        let mismatched = await failure(release("/Shellstar-1.0.1.dmg", size: images.size, digest: zeros), setup)
        check(mismatched as? UpdateFailure == .digest && ((try? String(contentsOf: log, encoding: .utf8)) ?? "").contains("SHA-256"),
              "A download that does not match GitHub's digest is refused, and the log says what it was")
        let short = await failure(release("/Shellstar-1.0.1.dmg", size: images.size + 1), setup)
        let long = await failure(release("/Shellstar-1.0.1.dmg", size: images.size - 1), setup)
        check(short as? UpdateFailure == .size && long as? UpdateFailure == .size, "So is one that is not the size GitHub said")
        let foreign = await failure(release("/other.dmg"), setup)
        check(foreign as? UpdateFailure == .foreign, "An image with another app is refused")
        let ahead = await failure(release("/ahead.dmg"), setup)
        check(ahead as? UpdateFailure == .version("1.0.2"), "So is one with another version than the release's")
        let older = await failure(release("/Shellstar-1.0.1.dmg"), setup, running: "1.0.1")
        check(older as? UpdateFailure == .older, "And one that is not newer")
        let empty = await failure(release("/empty.dmg"), setup)
        check(empty as? UpdateFailure == .missing, "An image without Shellstar.app is refused")
        // A copy on a disk with no room for another: the failure says so, and the copy stays as it was.
        let small = root.appendingPathComponent("small.dmg"), volume = root.appendingPathComponent("small")
        try fm.createDirectory(at: volume, withIntermediateDirectories: true)
        check(UpdateInstaller.run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "4m", "-fs", "HFS+", "-volname", "Small", small.path], within: .seconds(60))?.status == 0
              && UpdateInstaller.run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", volume.path, small.path], within: .seconds(60))?.status == 0,
              "A small disk is there for the next check")
        defer { _ = UpdateInstaller.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", volume.path], within: .seconds(60)) }
        var crowded = setup
        crowded.app = volume.appendingPathComponent("Shellstar.app")
        try tinyApp(crowded.app, version: "1.0.0")
        // Filled to the last blocks, a small write at a time, as a large one is refused whole.
        fm.createFile(atPath: volume.appendingPathComponent("filler").path, contents: nil)
        let filler = open(volume.appendingPathComponent("filler").path, O_WRONLY | O_APPEND)
        let block = [UInt8](repeating: 1, count: 4096)
        while write(filler, block, block.count) > 0 {}
        close(filler)
        let full = await failure(release("/Shellstar-1.0.1.dmg"), crowded)
        check(full as? UpdateFailure == .full && version(of: crowded.app) == "1.0.0" && UpdateFailure.full.text.contains("not enough room"),
              "An update that the disk has no room for says so, and the installed app stays: \(full.map { "\($0)" } ?? "installed")")
        func under(_ error: NSError) -> NSError { NSError(domain: NSURLErrorDomain, code: URLError.cannotWriteToFile.rawValue, userInfo: [NSUnderlyingErrorKey: error]) }
        check(UpdateFailure.of(under(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))), or: .download) == .full
              && UpdateFailure.of(CocoaError(.fileWriteOutOfSpace), or: .copy) == .full
              && UpdateFailure.of(under(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))), or: .download) == .download && UpdateFailure.of(nil, or: .copy) == .copy,
              "So does a download that the disk has no room for, and another failure keeps its own words")
        let before = server.requests.count
        var plain = setup
        plain.trust = .developer
        let built = await failure(release("/Shellstar-1.0.1.dmg"), plain)
        check(built as? UpdateFailure == .unsigned && server.requests.count == before, "A copy built here downloads nothing to install")
        var signed = setup
        signed.identity = UpdateIdentity(identifier: updateIdentifier, team: "ABCDE12345")
        func image(_ error: Error?) -> Bool { if case .imageSignature? = error as? UpdateFailure { true } else { false } }
        let unsure = await failure(release("/Shellstar-1.0.1.dmg"), signed)
        check(image(unsure), "A copy signed with a Developer ID refuses an image that is not signed with its team's and notarized, before it is attached")
        let unsigned = await failure(release("/unsigned.dmg"), setup)
        let logged = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        check(image(unsigned) && logged.contains("The disk image does not meet always"),
              "An image without a signature of its own is refused before it is attached, even with the test switch, and the log says so")
        let broken = await failure(release("/broken.dmg"), setup)
        check(image(broken), "and so is one that was changed after it was signed")
        // A link out of the app is not sealed by its signature, so an app with one does not pass.
        let linked = root.appendingPathComponent("linked/Shellstar.app")
        try tinyApp(linked, version: "1.0.1")
        try fm.createDirectory(at: linked.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: linked.appendingPathComponent("Contents/Resources/hosts").path, withDestinationPath: "/etc/hosts")
        let relinked = UpdateInstaller.run("/usr/bin/codesign", ["--force", "--sign", "-", linked.path], within: .seconds(60))
        check(relinked?.status == 0 && UpdateInstaller.verify(linked, requirement: "identifier \"\(updateIdentifier)\"") != nil,
              "An app with a link to a file outside it does not pass")
        let away = await failure(release("/away"), setup)
        check(away as? UpdateFailure == .status(302), "A redirect to plain http elsewhere is not followed")
        let slow = Task { try await UpdateInstaller.prepare(release("/slow.dmg"), setup: setup, running: "1.0.0", progress: { _, _ in }, verifying: {}) }
        try await Task.sleep(for: .milliseconds(300))
        slow.cancel()
        let cancelled: Bool
        do { _ = try await slow.value; cancelled = false } catch { cancelled = error is CancellationError }
        check(cancelled && downloads().isSubset(of: leftovers), "Cancel stops the download and leaves nothing behind")
        let tampered = root.appendingPathComponent("tampered/Shellstar.app")
        try fm.createDirectory(at: tampered.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: staged, to: tampered)
        try Data("changed".utf8).write(to: tampered.appendingPathComponent("Contents/Resources-note"))
        var info = UpdateInstaller.info(tampered) ?? [:]
        info["CFBundleName"] = "Changed"
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: tampered.appendingPathComponent("Contents/Info.plist"))
        check(UpdateInstaller.verify(tampered, requirement: "identifier \"\(updateIdentifier)\"") != nil
              && UpdateInstaller.verify(staged, requirement: "identifier \"com.example.other\"") != nil,
              "An app changed after it was signed, or of another identifier, does not pass")
        check(downloads().isSubset(of: leftovers) && version(of: installed) == "1.0.0", "Nothing that was refused stays, and the installed app is as it was")

        // Apple's word on the signatures: whether it has revoked them since, and Gatekeeper's.
        check(setup.revocationCheck == nil && signed.revocationCheck != nil,
              "A copy with a team asks Apple about a release's signatures; a test copy without one, which Apple never signed, does not")
        let seen = Shared<[String]>([])
        func asking(image: UpdateRevocation.Outcome = .holds, app: UpdateRevocation.Outcome = .holds) -> UpdateSetup {
            var asked = setup
            asked.revocation = UpdateRevocation(image: { url in
                seen.update { $0.append("image " + (UpdateInstaller.devices(of: url).isEmpty ? "closed" : "attached")) }
                return image
            }, app: { url in
                let found = UpdateInstaller.info(url)?["CFBundleShortVersionString"] as? String ?? ""
                seen.update { $0.append("app " + found + (url.path.contains("/Shellstar-Update-") ? " on the image" : "")) }
                return app
            })
            return asked
        }
        let good = release("/Shellstar-1.0.1.dmg", size: images.size, digest: images.digest)
        let fine = try await UpdateInstaller.prepare(good, setup: asking(), running: "1.0.0", progress: { _, _ in }, verifying: {})
        UpdateInstaller.discard(fine)
        check(seen.get() == ["image closed", "app 1.0.1"], "The image is asked about before it is attached, and the new app once it is staged")
        let revokedImage = await failure(good, asking(image: .revoked("CSSMERR_TP_CERT_REVOKED")))
        let revokedApp = await failure(good, asking(app: .revoked("revoked")))
        let refused = await failure(good, asking(app: .refused("rejected")))
        let offline = await failure(good, asking(app: .unknown("Network is down")))
        let offlineImage = await failure(good, asking(image: .unknown("Network is down")))
        let reasons = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        check(revokedImage as? UpdateFailure == .revoked("CSSMERR_TP_CERT_REVOKED") && revokedApp as? UpdateFailure == .revoked("revoked")
              && refused as? UpdateFailure == .gatekeeper("rejected") && offline as? UpdateFailure == .unconfirmed("Network is down")
              && offlineImage as? UpdateFailure == .unconfirmed("Network is down")
              && reasons.contains("The disk image: Apple has revoked its signature") && reasons.contains("Gatekeeper refuses it: rejected")
              && reasons.contains("Apple could not be asked whether its signature holds: Network is down"),
              "A signature Apple has revoked, an app Gatekeeper refuses, and Apple out of reach each stop the install, and the log says which")
        check(UpdateFailure.unconfirmed("").text.contains("online") && UpdateFailure.revoked("").text.contains("revoked")
              && [UpdateFailure.revoked(""), .gatekeeper(""), .unconfirmed("")].allSatisfy { $0.text.hasSuffix(".") },
              "Each says why in a line of its own, and Apple out of reach says to check that the Mac is online")
        check(downloads().isSubset(of: leftovers) && version(of: installed) == "1.0.0" && UpdateInstaller.devices(of: images.good).isEmpty,
              "After any of them nothing stays: no download, no staged app, no attached image, and the installed app is as it was")
        check(UpdateRevocation.trusted(errSecCertificateRevoked, "r") == .revoked("r")
              && UpdateRevocation.trusted(OSStatus(CSSMERR_TP_CERT_REVOKED), "r") == .revoked("r")
              && UpdateRevocation.trusted(errSecIncompleteCertRevocationCheck, "o") == .unknown("o")
              && UpdateRevocation.trusted(errSecNotTrusted, "n") == .unknown("n"),
              "A certificate is revoked only when Apple says so; a missing answer is not knowing, never a pass")
        check(UpdateRevocation.assessed((0, "", "a.app: accepted\nsource=Notarized Developer ID\n")) == .holds
              && UpdateRevocation.assessed((3, "", "a.app: CSSMERR_TP_CERT_REVOKED\n")) == .revoked("a.app: CSSMERR_TP_CERT_REVOKED")
              && UpdateRevocation.assessed((3, "", "a.app: rejected\nsource=Unnotarized Developer ID\n")) == .refused("a.app: rejected source=Unnotarized Developer ID")
              && UpdateRevocation.assessed(nil) == .unknown("Gatekeeper did not answer."),
              "Gatekeeper's answer is read: accepted, revoked, refused, or none")
        // The real checks, on an app signed for this Mac alone: it has no certificate to ask about, and Gatekeeper
        // would not open it.
        check(UpdateRevocation.certificates(of: staged) == .unknown("Its certificates cannot be read.")
              && { if case .refused = UpdateRevocation.gatekeeper(staged) { true } else { false } }(),
              "Apple's checks find no certificate in an app signed for this Mac alone, and Gatekeeper refuses it")

        // The worker puts it in place once the app has quit.
        var opened: [UpdateWorker.Opening] = []
        let status = UpdateWorker.run(pid: try exited(), staged: staged, installed: installed, log: UpdateLog(url: log), trust: .adhoc,
                                      identity: UpdateIdentity(identifier: updateIdentifier, team: nil), open: { opened.append($0); return true })
        let said = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        check(status == 0 && version(of: installed) == "1.0.1" && !fm.fileExists(atPath: staged.path)
              && !fm.fileExists(atPath: staged.deletingLastPathComponent().path) && opened == [.app(real(installed))]
              && UpdateInstaller.verify(installed, requirement: "identifier \"\(updateIdentifier)\"") == nil
              && said.contains("The new app is in place at \(real(installed).path)."),
              "The worker swaps the two apps, removes the old one and opens the new one, and says so in the log")
    }

    /// A process that has ended.
    static func exited() throws -> pid_t {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try task.run()
        task.waitUntilExit()
        return task.processIdentifier
    }

    // MARK: The worker, on its own

    private static func updateWorker(_ root: URL) throws {
        let folder = root.appendingPathComponent("worker"), log = UpdateLog(url: folder.appendingPathComponent("Update.log"))
        let installed = folder.appendingPathComponent("Applications/Shellstar.app")
        try tinyApp(installed, version: "1.0.0")
        let home = real(installed), own = UpdateIdentity(identifier: updateIdentifier, team: nil)
        /// A new app where the updater puts one: in a folder that macOS makes for a replacement of the installed app.
        func staged(_ version: String, identifier: String = updateIdentifier) throws -> URL {
            let beside = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
            let app = beside.appendingPathComponent("Shellstar.app")
            try tinyApp(app, identifier: identifier, version: version)
            return app
        }
        /// An app anywhere else, as a command line can name one.
        func elsewhere(_ version: String) throws -> URL {
            let app = folder.appendingPathComponent("elsewhere-" + UUID().uuidString + "/Shellstar.app")
            try tinyApp(app, version: version)
            return app
        }
        func left(_ app: URL) -> Bool { fm.fileExists(atPath: app.appendingPathComponent("Contents/Info.plist").path) }
        func clear(_ app: URL) {
            try? fm.removeItem(at: app)
            rmdir(app.deletingLastPathComponent().path)
        }
        var opened: [UpdateWorker.Opening] = []
        func run(_ pid: pid_t, _ app: URL, trust: UpdateTrust = .adhoc, identity: UpdateIdentity? = own, patience: Duration = .seconds(30),
                 swapped: () -> Void = {}) -> Int32 {
            opened = []
            return UpdateWorker.run(pid: pid, staged: app, installed: installed, log: log, trust: trust, identity: identity, patience: patience,
                                    open: { opened.append($0); return true }, swapped: swapped)
        }
        let waiting = try staged("1.0.1")
        check(run(getpid(), waiting, patience: .milliseconds(300)) == 1 && version(of: installed) == "1.0.0" && opened.isEmpty && !left(waiting),
              "While the app does not quit, the worker gives up, changes nothing and opens nothing, and the new app, which passed, goes")
        check(run(try exited(), folder.appendingPathComponent("none/Shellstar.app")) == 1 && version(of: installed) == "1.0.0" && opened == [.app(home)],
              "Without a new app it leaves the old one and opens it again")

        // It takes nothing on trust from its command line, and removes nothing that it turned down.
        let victim = folder.appendingPathComponent("victim")
        try fm.createDirectory(at: victim, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: victim.appendingPathComponent("keep.txt"))
        check(run(try exited(), victim) == 1 && fm.fileExists(atPath: victim.appendingPathComponent("keep.txt").path) && version(of: installed) == "1.0.0"
              && opened == [.app(home)], "A folder of the person's named as the new app is refused and left as it was")
        let outside = try elsewhere("1.0.3")
        check(run(try exited(), outside) == 1 && left(outside) && version(of: installed) == "1.0.0",
              "So is a newer app of its own outside a folder that macOS made for a replacement")
        let beside = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
        let target = try elsewhere("1.0.4")
        try fm.createSymbolicLink(at: beside.appendingPathComponent("Shellstar.app"), withDestinationURL: target)
        check(run(try exited(), beside.appendingPathComponent("Shellstar.app")) == 1 && left(target) && version(of: installed) == "1.0.0",
              "and a link to one in that folder")
        clear(beside.appendingPathComponent("Shellstar.app"))
        let older = try staged("0.9.0"), same = try staged("1.0.0"), gone = try exited()
        check(run(try exited(), older) == 1 && run(gone, same) == 1 && left(older) && left(same) && version(of: installed) == "1.0.0"
              && opened == [.app(home)], "An app that is not newer than the installed one is refused: no downgrade")
        let foreign = try staged("1.0.1", identifier: "com.example.other")
        check(run(try exited(), foreign) == 1 && version(of: installed) == "1.0.0" && opened == [.app(home)] && left(foreign),
              "An app of another identifier is refused, and left where it is")
        let tampered = try staged("1.0.1")
        try Data("changed".utf8).write(to: tampered.appendingPathComponent("Contents/MacOS/Tiny"), options: .atomic)
        check(run(try exited(), tampered) == 1 && version(of: installed) == "1.0.0" && opened == [.app(home)] && left(tampered),
              "So is one that was changed after it was checked")
        let unchecked = try staged("1.0.1")
        check(run(try exited(), unchecked, trust: .developer) == 1 && version(of: installed) == "1.0.0" && opened.isEmpty && left(unchecked),
              "Without a team to check against, the worker installs nothing and opens nothing")
        let ended = try exited()
        check(run(try exited(), unchecked, identity: UpdateIdentity(identifier: "com.example.other", team: nil)) == 1
              && run(ended, unchecked, identity: UpdateIdentity(identifier: updateIdentifier, team: "ABCDE12345")) == 1
              && version(of: installed) == "1.0.0" && opened.isEmpty && left(unchecked),
              "and it replaces only an app of its own identifier and team: another one it neither changes nor opens")
        for app in [outside, target, older, same, foreign, tampered, unchecked] { clear(app) }
        opened = []
        let missing = folder.appendingPathComponent("missing/Shellstar.app")
        let nowhere = try staged("1.0.1")
        check(UpdateWorker.run(pid: try exited(), staged: nowhere, installed: missing, log: log, trust: .adhoc, identity: own,
                               open: { opened.append($0); return true }) == 1 && opened == [.identifier(updateIdentifier)] && left(nowhere),
              "When the app was moved before it quit, the worker opens it where Launch Services knows it is")
        clear(nowhere)

        chmod(installed.deletingLastPathComponent().path, 0o555)
        let blocked = run(try exited(), try staged("1.0.1"))
        chmod(installed.deletingLastPathComponent().path, 0o755)
        check(blocked == 1 && version(of: installed) == "1.0.0" && opened == [.app(home)], "When the swap fails, the old app stays and opens again")
        let changing = try staged("1.0.1")
        let undone = run(try exited(), changing, swapped: {
            try? Data("changed".utf8).write(to: installed.appendingPathComponent("Contents/MacOS/Tiny"), options: .atomic)
        })
        check(undone == 1 && version(of: installed) == "1.0.0" && UpdateInstaller.verify(installed, requirement: "identifier \"\(updateIdentifier)\"") == nil
              && version(of: changing) == "1.0.1" && opened == [.app(home)],
              "An app that is changed as it is swapped in does not pass the check in its place, and the old one goes back")
        clear(changing)

        // The app moves while it quits.
        let moved = folder.appendingPathComponent("Moved/Shellstar.app")
        try fm.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mover = Process()
        mover.executableURL = URL(fileURLWithPath: "/bin/sleep")
        mover.arguments = ["1"]
        try mover.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { try? fm.moveItem(at: installed, to: moved) }
        let away = try staged("1.0.1")
        check(run(mover.processIdentifier, away) == 1 && version(of: moved) == "1.0.0" && opened == [.identifier(updateIdentifier)],
              "and the worker opens it where it went")
        try fm.moveItem(at: moved, to: installed)
        clear(away)

        // A beta in place: the worker takes the final version of it, and never an earlier prerelease.
        check(run(try exited(), try staged("1.0.1-beta.1")) == 0 && version(of: installed) == "1.0.1-beta.1" && opened == [.app(home)],
              "The worker puts a beta in place of the final version before it")
        let alpha = try staged("1.0.1-alpha.1")
        check(run(try exited(), alpha) == 1 && left(alpha) && version(of: installed) == "1.0.1-beta.1", "but no alpha in place of the beta")
        clear(alpha)
        check(run(try exited(), try staged("1.0.1")) == 0 && version(of: installed) == "1.0.1" && opened == [.app(home)],
              "and the final version in place of the beta")

        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["1"]
        try sleeper.run()
        let started = Date()
        check(run(sleeper.processIdentifier, try staged("1.0.2")) == 0 && Date().timeIntervalSince(started) > 0.5 && version(of: installed) == "1.0.2"
              && opened == [.app(home)], "It waits for the app to quit, then swaps")
        check(UpdateWorker.main([]) == 64 && UpdateWorker.main(["1", "/a", "/b"]) == 64 && UpdateWorker.main(["12", "a", "/b"]) == 64
              && UpdateWorker.main(["x", "/a", "/b"]) == 64, "Anything but a process and two full paths is refused")
        // Here the parent is whatever started the checks, never the process named.
        let other = folder.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: other.appendingPathComponent("keep.txt"))
        check(UpdateWorker.main([String(try exited()), other.path, installed.path]) == 1 && fm.fileExists(atPath: other.appendingPathComponent("keep.txt").path)
              && version(of: installed) == "1.0.2", "Started by anyone but the process it names, as Launch Services starts it, the worker does nothing at all")

        // The real thing: the app's own program, in its bundle, started with the hidden argument.
        let plist = NSDictionary(contentsOfFile: "Info.plist")
        let program = URL(fileURLWithPath: "build/Shellstar-\(plist?["CFBundleShortVersionString"] as? String ?? "").app/Contents/MacOS/Launcher")
        let identifier = plist?["CFBundleIdentifier"] as? String ?? ""
        check(fm.isExecutableFile(atPath: program.path) && !identifier.isEmpty, "The app was built, so its worker can be tried")
        let profile = folder.appendingPathComponent("home"), written = profile.appendingPathComponent("Library/Logs/Shellstar/Update.log")
        try fm.createDirectory(at: profile, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = profile.path
        environment["SHELLSTAR_UPDATE_TRUST"] = "adhoc"
        check(UpdateWorker.startable(executable: program, code: UpdateWorker.code(of: program)),
              "Started with the hidden argument alone, the app's program answers at once, so the app knows the worker runs")
        check(!UpdateWorker.startable(executable: program, code: Data([1, 2, 3])) && !UpdateWorker.startable(executable: nil),
              "A program that is not the app's own code, or none, is not tried")
        // The installed app here is not the program's own identifier, so the worker changes nothing and opens nothing.
        let candidate = try staged("1.0.3")
        let worker = try UpdateWorker.launch(UpdateHandOff(staged: candidate, installed: installed), executable: program,
                                             code: UpdateWorker.code(of: program), environment: environment)
        for _ in 0 ..< 300 where worker.isRunning { usleep(100_000) }
        var said = (try? String(contentsOf: written, encoding: .utf8)) ?? ""
        check(!worker.isRunning && worker.terminationStatus == 1
              && worker.executableURL?.standardizedFileURL.path == program.standardizedFileURL.path,
              "The app's program runs as the worker from its own bundle and tells this process it is ready")
        check(said.contains("\(home.path) is not \(identifier) as this copy is signed.") && left(candidate) && version(of: installed) == "1.0.2",
              "It replaces only its own app, and writes to ~/Library/Logs/Shellstar/Update.log")
        func refused(_ launch: () throws -> Process) -> Bool {
            do { _ = try launch(); return false } catch { return error as? UpdateFailure == .worker }
        }
        let stranger = try exited()
        check(refused { try UpdateWorker.launch(UpdateHandOff(staged: candidate, installed: installed), pid: stranger, executable: program,
                                                code: UpdateWorker.code(of: program), environment: environment) },
              "Asked to wait for a process that did not start it, the worker refuses, and starting it fails")
        said = (try? String(contentsOf: written, encoding: .utf8)) ?? ""
        check(said.contains("Refused: process \(stranger) did not start this one. Nothing was changed."), "and the log says so")
        check(refused { try UpdateWorker.launch(UpdateHandOff(staged: candidate, installed: installed), executable: program, code: Data([1, 2, 3]),
                                                environment: environment) }
              && (try? String(contentsOf: written, encoding: .utf8)) == said,
              "A copy that is not the app's own code is not run")
        clear(candidate)
    }

    // MARK: The window, the menu item and quitting to install

    private static func updateApplication(_ root: URL, _ server: ReleaseServer, _ images: UpdateImages) async throws {
        guard let app = NSApp as? TestApp else { fatalError("FAILED: The checks must not use the real application object") }
        let folder = root.appendingPathComponent("desk"), installed = folder.appendingPathComponent("Applications/Shellstar.app")
        try tinyApp(installed, version: "1.0.0")
        let store = Store(folder.appendingPathComponent("settings"))
        try store.setMenuBar(false)
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let updates = picker.updates
        updates.running = "1.0.0"
        updates.setup = UpdateSetup(feed: server.url("/feed"), identity: UpdateIdentity(identifier: updateIdentifier, team: nil), trust: .adhoc,
                                    app: installed, log: UpdateLog(url: folder.appendingPathComponent("Update.log")))
        let delegate = AppDelegate(forceWindow: true, state: picker)
        var fronted: [NSWindow] = [], raised: [NSWindow] = []
        delegate.front = { window, _ in fronted.append(window) }
        delegate.raise = { raised.append($0) }
        func wait(until done: () -> Bool) async throws {
            for _ in 0 ..< 1200 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        }

        let menus = MainMenu.make(target: delegate, action: #selector(AppDelegate.run(_:)))
        let items = menus.bar.items.first?.submenu?.items ?? []
        check(items.count > 3 && items[0].title == "About Shellstar" && items[1].title == "Check for Updates…"
              && items[1].action == #selector(AppDelegate.checkForUpdates(_:)) && items[1].target == nil && items[1].keyEquivalent.isEmpty
              && items[2].isSeparatorItem && delegate.validateMenuItem(items[1]),
              "The app menu has Check for Updates… after About Shellstar, for the app delegate")
        check(items[0].action == #selector(AppDelegate.showAbout(_:)) && items[0].target == nil && delegate.validateMenuItem(items[0]),
              "About Shellstar is the app delegate's, so that its panel says the version in words")

        // Asked for in the menu: the window comes at once and says what GitHub answered.
        delegate.checkForUpdates(nil)
        guard let window = delegate.updateWindow, fronted.last === window else { fatalError("FAILED: Check for Updates… shows the update window") }
        try await wait { updates.phase == .current }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        try await settle(window)
        var found = elements(window)
        check(window.title == "Software Update" && window.styleMask.contains(.closable) && !window.styleMask.contains(.resizable)
              && found.contains { $0.text == "Shellstar is up to date" } && found.contains { $0.role == "AXButton" && $0.text == "OK" },
              "Check for Updates… shows its window and says that Shellstar is up to date, when GitHub lists nothing")
        let feed = Data(#"""
        [{"tag_name":"v1.0.1","draft":false,"prerelease":false,"html_url":"https://github.com/Scorpio3310/shellstar/releases/tag/v1.0.1",
          "body":"## What's new\n- **Software Update** in the app menu\n- Fixes for the status bar",
          "assets":[{"name":"Shellstar-1.0.1.dmg","size":\#(images.size),"digest":"sha256:\#(images.digest)",
                     "browser_download_url":"\#(server.url("/Shellstar-1.0.1.dmg").absoluteString)"}]}]
        """#.utf8)
        server.answer("/feed", .init(body: feed))
        delegate.checkForUpdates(nil)
        try await wait { updates.release != nil }
        try await settle(window)
        found = elements(window)
        func button(_ title: String) -> Element? { found.first { $0.role == "AXButton" && $0.text == title } }
        // The window comes when asked for, and again with the answer, in case another window went in front meanwhile.
        check(updates.release?.version == "1.0.1" && updates.place == .installable && fronted.count == 3 && fronted.last === window
              && found.contains { $0.text == "Shellstar 1.0.1" }
              && found.contains { $0.text == "A new version is out. You have 1.0.0." }
              && found.contains { $0.text.contains("Software Update") && $0.text.contains("in the app menu") }
              && button("Install and Relaunch") != nil && button("Later") != nil && button("Skip This Version") != nil && button("Download") == nil
              && window.frame.height < 560,
              "A new version shows its name, what is new, Install and Relaunch, Later and Skip This Version")
        check(button("Later")?.press() == true && updates.progress == .none && updates.release != nil, "Later closes the window and keeps the release")

        // The daily look announces it without taking the keyboard. Here, without notifications, it puts the window up behind.
        updates.checked = nil
        await updates.tick()
        check(raised.count == 1 && raised.first === window && fronted.count == 3, "A daily look that finds a new version puts the window up quietly")
        await updates.tick()
        check(raised.count == 1, "Once")
        try await settle(window)
        found = elements(window)
        check(button("Skip This Version")?.press() == true, "Skip This Version")
        await updates.settled()
        check(store.appUpdateRecord().skipped == "1.0.1", "is remembered")
        updates.checked = nil
        await updates.tick()
        check(raised.count == 1, "and the version is not announced again")

        // A click on the notification about it: macOS sends a reopen with the click, and the update window stays in front.
        let clicks = fronted.count
        delegate.updateNotificationClicked()
        let reopened = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: true)
        check(!reopened && fronted.count == clicks + 2 && fronted.suffix(2).allSatisfy { $0 === window },
              "A click on the update notification ends with the update window in front, also after the reopen that comes with it")
        try await settle(window)
        found = elements(window)
        check(found.contains { $0.text.contains("You skipped this version. Choose Later to be reminded of it again.") }, "The window says the version was skipped")

        // A copy that cannot replace itself offers Download instead.
        var elsewhere = updates.setup
        elsewhere.app = root.appendingPathComponent("AppTranslocation/0A1B/d/Shellstar.app")
        updates.setup = elsewhere
        delegate.checkForUpdates(nil)
        try await wait { updates.release != nil && updates.phase != .checking }
        try await settle(window)
        found = elements(window)
        check(updates.place == .translocated && button("Download") != nil && button("Install and Relaunch") == nil
              && found.contains { $0.text == UpdatePlace.translocated.reason }, "Where the app cannot replace itself, the window offers Download and says why")
        var pages: [URL] = []
        updates.openPage = { pages.append($0) }
        check(button("Download")?.press() == true && pages == [URL(string: "https://github.com/Scorpio3310/shellstar/releases/tag/v1.0.1")!],
              "Download opens the release's page")

        // Install and Relaunch downloads, checks, and asks the app to quit, the way Quit does.
        var restored = updates.setup
        restored.app = installed
        updates.setup = restored
        delegate.checkForUpdates(nil)
        try await wait { updates.release != nil && updates.phase != .checking }
        try await settle(window)
        found = elements(window)
        let quits = app.quits
        check(button("Install and Relaunch")?.press() == true, "Install and Relaunch")
        func failed() -> Bool { if case .failed = updates.progress { true } else { false } }
        try await wait { app.quits > quits && updates.progress != .relaunching || failed() }
        check(app.quits == quits + 1 && updates.progress == .ready && updates.handOff.map { version(of: $0.staged) } == "1.0.1"
              && version(of: installed) == "1.0.0" && updates.skipped == nil,
              "downloads and checks the new version, then quits as Quit does; a quit that was cancelled keeps it ready; and the skip is taken back")
        guard let handOff = updates.handOff else { fatalError("FAILED: The new app waits beside the installed one") }
        var spawned: [UpdateHandOff] = []
        updates.spawn = { spawned.append($0) }
        updates.install()
        check(updates.progress == .relaunching, "Install and Relaunch again quits at once")
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        check(spawned == [handOff], "As the app ends, the worker is started with the new app and the installed one")
        try await wait { app.quits == quits + 2 && updates.progress == .ready }
        // A worker that macOS would not run: the app does not quit, says so, and lets go of the new app.
        let kept = handOff.staged
        try fm.copyItem(at: handOff.staged, to: folder.appendingPathComponent("kept.app"))
        updates.startable = { false }
        updates.install()
        check(app.quits == quits + 2 && updates.progress == .failed(UpdateFailure.worker.text) && updates.handOff == nil && !fm.fileExists(atPath: kept.path),
              "When macOS would not run the worker, Install and Relaunch leaves the app open, says why, and removes the new app")
        updates.startable = { true }
        try fm.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.moveItem(at: folder.appendingPathComponent("kept.app"), to: kept)
        var opened: [UpdateWorker.Opening] = []
        let status = UpdateWorker.run(pid: try exited(), staged: handOff.staged, installed: installed, log: UpdateLog(url: nil), trust: .adhoc,
                                      identity: UpdateIdentity(identifier: updateIdentifier, team: nil), open: { opened.append($0); return true })
        check(status == 0 && version(of: installed) == "1.0.1" && opened == [.app(real(installed))], "and the worker puts it in place")

        // An ordinary quit with a new app waiting removes it.
        try await Task.sleep(for: .milliseconds(100))
        let stale = folder.appendingPathComponent("stale/Shellstar.app")
        try tinyApp(stale, version: "1.0.2")
        updates.cancel()
        check(updates.handOff == nil && updates.progress == .none, "Cancel lets go of what was made ready")
        spawned = []
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        check(spawned.isEmpty, "An ordinary quit starts no worker")
        window.close()
        check(!window.isVisible, "The window closes")
    }

    // MARK: Settings

    private static func updateSettings(_ root: URL) async throws {
        func found(_ query: String) -> [String] { SettingsCatalog.search(query).flatMap(\.rows).map(\.id) }
        let rows: Set = [Store.appUpdates, "check-updates"]
        check(Set(found("upgrade")).isSuperset(of: rows) && Set(found("update")).isSuperset(of: rows.union(["harness-updates"]))
              && Set(found("GitHub")).isSuperset(of: rows) && Set(found("new version")).isSuperset(of: rows) && found("GitHub release") == Array(rows).sorted(),
              "“upgrade”, “update”, “GitHub” and “new version” find the rows of Software Update")
        check(SettingsCatalog.rows(in: .about).map(\.id) == [Store.appUpdates, Store.updateChannel, "check-updates", "settings-folder", "reset"]
              && SettingsCatalog.sections(in: .about).map(\.title) == ["Software Update", "Settings"]
              && SettingsCatalog.sections(in: .about).first?.footer.contains("nothing else") == true,
              "About has Software Update above Settings, with a footer on what the request says")
        check(found("beta") == [Store.updateChannel] && found("release candidate") == [Store.updateChannel] && found("channel") == [Store.updateChannel],
              "“beta”, “release candidate” and “channel” find Update Channel")

        let store = Store(root.appendingPathComponent("settings-pane"))
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        picker.reload()
        let asked = Shared(0), channels = Shared<[UpdateChannel]>([])
        picker.updates.fetch = { _, _, channel in asked.update { $0 += 1 }; channels.update { $0.append(channel) }; return .none }
        picker.updates.setup = UpdateSetup(feed: URL(string: "http://127.0.0.1:1/releases")!, identity: nil, trust: .developer,
                                           app: root, log: UpdateLog(url: nil))
        picker.settingsNavigation.show(.about)
        let window = LauncherWindow.make(root: SettingsView(state: picker), size: LauncherLayout.settings, minimum: LauncherLayout.settingsMinimum)
        defer { window.contentViewController = nil; window.close() }
        try await settle(window)
        var shown = elements(window)
        func toggle() -> Element? { shown.first { $0.role == "AXCheckBox" && $0.text == "Check for Updates Automatically" } }
        func button(_ title: String) -> Element? { shown.first { $0.role == "AXButton" && $0.text == title } }
        check(toggle()?.value == "1" && button("Check Now") != nil && shown.contains { $0.text == "Asks GitHub now whether a newer Shellstar is out." },
              "About has the switch, on, and Check Now with what it does")
        check(toggle()?.press() == true, "The switch can be turned off")
        await picker.settled()
        check(!picker.updates.automatic && !store.appUpdates, "and it is off in app-updates")
        picker.setAutomaticUpdates(true)
        await picker.settled()
        check(button("Check Now")?.press() == true, "Check Now")
        try await settle(window)
        shown = elements(window)
        check(asked.get() == 1 && shown.contains { $0.role == "AXStaticText" && $0.text.hasPrefix("Shellstar is up to date. Checked today at ") },
              "asks GitHub, and the row says when, and that Shellstar is up to date")

        // Update Channel, beside the switch.
        let channel = SettingsCatalog.row(Store.updateChannel)
        check(shown.contains { $0.text == "Update Channel" } && shown.contains { $0.text == channel.detail } && channels.get() == [.stable],
              "About has Update Channel, which says what each channel gets, and Check Now asked for Stable")
        picker.setUpdateChannel(.beta)
        await picker.settled()
        try await settle(window)
        shown = elements(window)
        check(button("Check Now")?.press() == true, "Check Now")
        try await settle(window)
        check(store.updateChannel == .beta && channels.get() == [.stable, .beta], "asks for Beta at once once Beta is chosen")
        picker.updates.running = "1.0.0-beta.1"
        picker.setUpdateChannel(.stable)
        await picker.settled()
        try await settle(window)
        shown = elements(window)
        check(shown.contains { $0.text == "This copy is a beta, so it gets beta versions too." } && !shown.contains { $0.text == channel.detail }
              && channel.help.contains("A copy that is itself a beta gets beta versions whatever this says."),
              "On a beta copy, Stable says that the copy gets beta versions too")
    }

    // MARK: Pictures

    /// The update window as it offers a new version, as it downloads it, and where it can only offer Download.
    static func renderUpdates(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let updates = SoftwareUpdate(store: state.store, running: "1.0.0")
        let notes = """
        ## What's new
        - **Software Update.** Shellstar checks GitHub once a day and installs a new version when you choose Install and Relaunch.
        - The status bar shows the model's prefill speed while a prompt is read.

        ## Fixes
        - A chat that was resumed keeps its title.
        - Settings › About shows when Shellstar last checked for updates.
        """
        updates.phase = .available(UpdateRelease(version: "1.0.1", notes: notes, page: UpdateFeed.page,
                                                 asset: URL(string: "https://example.com/Shellstar-1.0.1.dmg")!, size: 31_457_280, digest: nil))
        // The app's own icon, as the app shows it, rather than the plain one of a program without a bundle.
        let plist = NSDictionary(contentsOfFile: "Info.plist")?["CFBundleShortVersionString"] as? String ?? ""
        if let icon = NSImage(contentsOfFile: "build/Shellstar-\(plist).app/Contents/Resources/AppIcon.icns") { NSApp.applicationIconImage = icon }
        // Nil is the program's own icon again, for the pictures that follow.
        defer { NSApp.applicationIconImage = nil }
        func draw(_ name: String) throws {
            let view = UpdateView(updates: updates)
            try render(AnyView(view), name, NSHostingView(rootView: view).fittingSize)
        }
        updates.place = .installable
        try draw("Update-" + suffix)
        updates.progress = .downloading(received: 12_582_912, total: 31_457_280)
        try draw("Update-" + suffix + "-Downloading")
        updates.progress = .none
        updates.place = .translocated
        try draw("Update-" + suffix + "-Download")
        updates.phase = .current
        try draw("Update-" + suffix + "-Current")
    }
}
