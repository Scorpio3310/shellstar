import AppKit
import SwiftTerm

/// Answers for a chat's terminal in place of the terminal itself. SwiftTerm's own answers to the
/// clipboard escape (OSC 52) hand the clipboard to whatever is printed in the terminal: a program,
/// or a file that is shown, could read what was copied last and replace it with a command to paste.
/// Here neither happens, as in Terminal. Copy and paste with the keyboard and the menu are untouched,
/// and so is everything else, which goes on to the terminal as before.
///
/// It also lets the chat's browser see two things: a web link the person clicks, which `opensLink` may open
/// beside the chat instead of in the person's browser, and the rows of the screen that changed, in which
/// `printed` looks for a dev server's address.
@MainActor
final class TerminalGate: TerminalViewDelegate {
    private weak var view: LocalProcessTerminalView?
    /// A link the person clicked in the terminal. True: it was opened here, and the terminal does nothing more.
    var opensLink: ((URL) -> Bool)?
    /// A path the person clicked in the terminal, as the program printed it, and whether SwiftTerm refuses it, as it
    /// does a file that could run code. True: the file was opened here.
    var opensFile: ((_ link: String, _ refused: Bool) -> Bool)?
    /// Lines of the screen that changed, from `start` to `end`, to look for addresses a program printed.
    var printed: ((LocalProcessTerminalView, Int, Int) -> Void)?
    /// Takes the terminal's place behind the gate in the checks, so that a link they let through opens nothing.
    private weak var standIn: TerminalViewDelegate?
    /// The terminal as SwiftTerm's delegate, which is what it would be without this.
    private var inner: TerminalViewDelegate? { standIn ?? view }
    init(_ view: LocalProcessTerminalView, passingOn standIn: TerminalViewDelegate? = nil) {
        self.view = view
        self.standIn = standIn
        // SwiftTerm tells its delegate which rows changed only when asked to.
        view.notifyUpdateChanges = true
    }

    /// A link as the browser takes it: an http or https address with a host. Paths, `mailto:` and the rest stay
    /// the terminal's to open.
    nonisolated static func web(_ link: String) -> URL? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 8192, let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host(percentEncoded: true)?.isEmpty == false else { return nil }
        return url
    }

    func clipboardCopy(source: TerminalView, content: Data) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        inner?.sizeChanged(source: source, newCols: newCols, newRows: newRows)
    }
    func setTerminalTitle(source: TerminalView, title: String) { inner?.setTerminalTitle(source: source, title: title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        inner?.hostCurrentDirectoryUpdate(source: source, directory: directory)
    }
    // Only the terminal's own replies, such as a cursor report, and mouse reports pass here. What the person types or
    // pastes goes to the program past the delegate, so their Return is heard as a key, in `OpenChat.intercept`.
    func send(source: TerminalView, data: ArraySlice<UInt8>) { inner?.send(source: source, data: data) }
    func scrolled(source: TerminalView, position: Double) { inner?.scrolled(source: source, position: position) }
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        // The browser decides which links are its own: pages on this Mac, while it is on. The rest opens as before.
        if let url = Self.web(request.link), opensLink?(url) == true { return }
        // A path that shows on the screen. A link whose program chose the target behind other words (OSC 8) is SwiftTerm's.
        if !request.isExplicit, opensFile?(request.link, !request.isAllowedByDefaultPolicy()) == true { return }
        inner?.requestOpenLink(source: source, request: request)
    }
    @available(*, deprecated, message: "SwiftTerm still asks for it.")
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = Self.web(link), opensLink?(url) == true { return }
        inner?.requestOpenLink(source: source, link: link, params: params)
    }
    func bell(source: TerminalView) { inner?.bell(source: source) }
    func bell(source: TerminalView, style: BellStyle) { inner?.bell(source: source, style: style) }
    // The kitty clipboard protocol (OSC 5522) is the terminal's to answer, and it grants nothing unless asked to.
    func kittyClipboardCapabilities(source: TerminalView) -> KittyClipboardCapabilities {
        inner?.kittyClipboardCapabilities(source: source) ?? []
    }
    func kittyClipboardAvailableMimeTypes(source: TerminalView, location: KittyClipboardLocation) -> [String]? {
        inner?.kittyClipboardAvailableMimeTypes(source: source, location: location)
    }
    func kittyClipboardRead(source: TerminalView, location: KittyClipboardLocation, mimeType: String) -> KittyClipboardReadResult? {
        inner?.kittyClipboardRead(source: source, location: location, mimeType: mimeType)
    }
    func kittyClipboardWrite(source: TerminalView, location: KittyClipboardLocation,
                             content: KittyClipboardWriteContent) -> KittyClipboardWriteResult {
        inner?.kittyClipboardWrite(source: source, location: location, content: content) ?? .unsupported
    }
    func kittyClipboardRequestPermission(source: TerminalView, request: KittyClipboardPermissionRequest) -> KittyClipboardPermissionResult {
        inner?.kittyClipboardRequestPermission(source: source, request: request) ?? .deny
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) { inner?.iTermContent(source: source, content: content) }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {
        if let view, source === view { printed?(view, startY, endY) }
        inner?.rangeChanged(source: source, startY: startY, endY: endY)
    }
    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
        inner?.programStatusChanged(source: source, records: records)
    }
    func selectionFinished(source: TerminalView) { inner?.selectionFinished(source: source) }
    func progressReport(source: TerminalView, report: Terminal.ProgressReport) {
        inner?.progressReport(source: source, report: report)
    }
    func notification(source: TerminalView, title: String, body: String) {
        inner?.notification(source: source, title: title, body: body)
    }
}
