import AppKit
import WebKit

// Files between a page and the Mac, and a site that asks for a user name and password.
//
// All three are the person's alone. A page they work in gets the system's own panels: Open for a file it asks for, Save
// for one it offers. While the agent works in the browser nothing is chosen, saved or signed in, and the agent hears that
// only the person can. A page that offers files without the person having done anything in it gets none of them saved.

/// The system's panels. The checks put stand-ins in their place: no window opens there.
@MainActor struct BrowserPanels {
    /// The files a page gets, or nil: the page's view, who asks, and whether it takes several, and folders.
    var open: (WKWebView, String, Bool, Bool) async -> [URL]? = Self.choose
    /// Where a file is saved, or nil: the page's view, whose file it is, and its name.
    var save: (WKWebView, String, String) async -> URL? = Self.place

    private static func window(_ view: WKWebView) -> NSWindow? {
        #if TESTING
        return nil
        #else
        // A tab that is not shown is in a window of its own, off the screen.
        guard let window = view.window, window.isVisible, window.contentViewController != nil else { return nil }
        return window
        #endif
    }
    private static func choose(_ view: WKWebView, _ site: String, _ several: Bool, _ folders: Bool) async -> [URL]? {
        guard let window = window(view) else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = folders
        panel.allowsMultipleSelection = several
        panel.message = "What you choose goes to \(site)."
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }
    private static func place(_ view: WKWebView, _ site: String, _ name: String) async -> URL? {
        guard let window = window(view) else { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.message = "Download from \(site)"
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }
}

// MARK: - Who a file is for

extension BrowserHub {
    /// Whether a page may show the person a panel for a file: they have the browser, or the agent is not at work in the
    /// tab, and they did something there since they last said no to one.
    func offersFiles(_ record: Record) -> Bool {
        guard isOpen(record), !agents(record) else { return false }
        if record.isPersonal { return true }
        guard let acted = [record.tab.lastActed, record.stepped].compactMap({ $0 }).max() else { return false }
        return record.declinedFile.map { acted > $0 } ?? true
    }

    /// A page's file field was clicked.
    func chooseFiles(_ record: Record, _ site: String, several: Bool, folders: Bool) async -> [URL]? {
        guard offersFiles(record), let files = await panels.open(record.tab.webView, site, several, folders), isOpen(record), !files.isEmpty else { return nil }
        return files
    }

    /// A download of the person's begins: the file is asked for a place, and is there once it is whole.
    func save(_ record: Record, _ download: WKDownload, chosen: Bool) {
        let file = BrowserDownload(self, record, download, chosen: chosen)
        downloads[ObjectIdentifier(download)] = file
        download.delegate = file
    }
    func saved(_ download: WKDownload) { downloads[ObjectIdentifier(download)] = nil }
    /// Block Internet is on: what still comes from elsewhere stops.
    func stopDownloads(_ chat: UUID) {
        for (_, file) in downloads where file.chat == chat { file.stop { barred(chat, $0) } }
    }
}

/// One file on its way from a page to the place the person chose. It is written to a temporary folder first, so that
/// what is at that place is a whole file or none, and is replaced only by a whole one.
@MainActor final class BrowserDownload: NSObject, WKDownloadDelegate {
    let chat: UUID
    private weak var hub: BrowserHub?
    private weak var record: BrowserHub.Record?
    private let site: String
    /// The person chose Download in the page's menu.
    private let chosen: Bool
    private let begun = ContinuousClock.now
    private var name = "", place: URL?, part: URL?, folder: URL?
    /// Where the file comes from, after its redirects.
    private var source: URL?
    /// Said already, or not worth saying.
    private var quiet = false
    /// Held, so that its place among the hub's downloads stays its own.
    private let download: WKDownload

    init(_ hub: BrowserHub, _ record: BrowserHub.Record, _ download: WKDownload, chosen: Bool) {
        self.download = download
        self.hub = hub
        self.record = record
        self.chosen = chosen
        chat = record.chat
        site = record.page.url.map(BrowserHub.site) ?? "this page"
    }

    /// A file's name as a page suggests it, fit to suggest to the person: no folders, not hidden, not endless.
    static func name(_ suggested: String) -> String {
        var name = String(suggested.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }.drop { $0 == "." || $0.isWhitespace })
        name = name.filter { character in !character.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format } }
        if name.count > 200 {
            let end = (name as NSString).pathExtension
            name = String(name.prefix(180)) + (end.isEmpty || end.count > 19 ? "" : "." + end)
        }
        return name.isEmpty ? "Download" : name
    }

    /// Stops when `where` says so of the address the file comes from.
    func stop(_ whether: (URL) -> Bool) {
        guard let source = source ?? download.originalRequest?.url, whether(source) else { return }
        end("Block Internet is on for this chat, so the download from \(BrowserHub.site(source)) stopped.")
        download.cancel { _ in }
        clean()
    }
    private func end(_ words: String?) {
        guard !quiet else { return }
        quiet = true
        if let words { hub?.tabProblems[chat] = words }
    }
    private func clean() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        hub?.saved(download)
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        source = response.url
        name = Self.name(suggestedFilename)
        guard let hub, let record, let url = response.url else { return nil }
        if hub.barred(chat, url) {
            end(hub.barredWords(chat, url))
            return nil
        }
        if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 {
            end("\(name) was not downloaded: \(BrowserHub.site(url)) answered with error \(status).")
            return nil
        }
        // One panel at a time, and a no is a no to the page's other files too.
        while record.savingFile { try? await Task.sleep(for: .milliseconds(50)) }
        guard hub.isOpen(record), chosen || record.declinedFile.map({ $0 < begun }) ?? true else {
            quiet = true
            return nil
        }
        record.savingFile = true
        let answer = await hub.panels.save(record.tab.webView, site, name)
        record.savingFile = false
        guard let place = answer else {
            record.declinedFile = .now
            quiet = true
            return nil
        }
        // Switched on while the person was choosing.
        if hub.barred(chat, url) {
            end(hub.barredWords(chat, url))
            return nil
        }
        do {
            let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: place, create: true)
            (self.folder, self.place, name) = (folder, place, place.lastPathComponent)
            part = folder.appendingPathComponent("download")
        } catch {
            end("\(name) was not saved. \(error.localizedDescription)")
            return nil
        }
        return part
    }

    func download(_ download: WKDownload, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> WKDownload.RedirectPolicy {
        guard let url = request.url else { return .cancel }
        source = url
        guard hub?.barred(chat, url) != true else {
            end(hub?.barredWords(chat, url) ?? BrowserWall.refused(url))
            return .cancel
        }
        return .allow
    }

    func download(_ download: WKDownload, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let record, let hub, hub.isOpen(record) else { return (.performDefaultHandling, nil) }
        return await record.tab.webView(record.tab.webView, respondTo: challenge)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let part, let place else { return clean() }
        let name = name
        Task {
            // Another disk may take its time.
            let failure = await Task.detached { () -> String? in
                do {
                    try Self.move(part, to: place)
                    return nil
                } catch { return error.localizedDescription }
            }.value
            if let failure { end("\(name) was not saved. \(failure)") } else if let hub, hub.groups[chat] != nil {
                hub.savedNotes[chat] = "Saved \(name) in \(FileManager.default.displayName(atPath: place.deletingLastPathComponent().path))."
            }
            clean()
        }
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if (error as NSError).code != NSURLErrorCancelled { end("\(name.isEmpty ? "The file" : name) was not downloaded. \(BrowserTab.words(of: error))") }
        clean()
    }

    /// Puts the whole file in its place, marked as every browser marks what comes from the web, so that macOS checks it
    /// before it runs. Where it came from is not written down. A folder of that name is never replaced.
    nonisolated static func move(_ part: URL, to place: URL) throws {
        var part = part, values = URLResourceValues(), folder: ObjCBool = false
        values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String, kLSQuarantineAgentNameKey as String: "Shellstar"]
        try part.setResourceValues(values)
        let there = FileManager.default.fileExists(atPath: place.path, isDirectory: &folder)
        guard !(there && folder.boolValue) else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: place.path]) }
        // In one step on the same disk.
        if rename(part.path, place.path) == 0 { return }
        if there { try FileManager.default.removeItem(at: place) }
        try FileManager.default.moveItem(at: part, to: place)
    }
}

// MARK: - A site that asks for a user name and password

extension BrowserHub {
    /// A site asks for a user name and password before it answers. The person's prompt shows over the page. The agent is
    /// never asked, and gets none that the person gave.
    func signIn(_ record: Record, _ site: String, plain: Bool, again: Bool) async -> BrowserDialog.Answer {
        guard isOpen(record) else { return .cancel }
        guard !agents(record) else {
            let line = "\(site) asks for a user name and password, which only the person can give. Ask them to open the page themselves."
            tell(record.chat, line, replacing: line)
            return .cancel
        }
        var dialog = BrowserDialog(kind: .signIn, site: site, message: BrowserDialog.signInWords(plain: plain, again: again))
        dialog.tab = record.name
        return await waits(record, dialog)
    }
}

extension BrowserDialog {
    static func signInWords(plain: Bool, again: Bool) -> String {
        (again ? "The user name or password was not right. " : "")
            + (plain ? "This site asks for a user name and password. They are sent unencrypted, and Shellstar does not keep them."
                     : "This site asks for a user name and password. Shellstar does not keep them.")
    }
}
