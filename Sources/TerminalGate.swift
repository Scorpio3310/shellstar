import AppKit
import SwiftTerm

/// Answers for a chat's terminal in place of the terminal itself. SwiftTerm's own answers to the
/// clipboard escape (OSC 52) hand the clipboard to whatever is printed in the terminal: a program,
/// or a file that is shown, could read what was copied last and replace it with a command to paste.
/// Here neither happens, as in Terminal. Copy and paste with the keyboard and the menu are untouched,
/// and so is everything else, which goes on to the terminal as before.
@MainActor
final class TerminalGate: TerminalViewDelegate {
    private weak var view: LocalProcessTerminalView?
    /// The terminal as SwiftTerm's delegate, which is what it would be without this.
    private var inner: TerminalViewDelegate? { view }
    init(_ view: LocalProcessTerminalView) { self.view = view }

    func clipboardCopy(source: TerminalView, content: Data) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        inner?.sizeChanged(source: source, newCols: newCols, newRows: newRows)
    }
    func setTerminalTitle(source: TerminalView, title: String) { inner?.setTerminalTitle(source: source, title: title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        inner?.hostCurrentDirectoryUpdate(source: source, directory: directory)
    }
    func send(source: TerminalView, data: ArraySlice<UInt8>) { inner?.send(source: source, data: data) }
    func scrolled(source: TerminalView, position: Double) { inner?.scrolled(source: source, position: position) }
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        inner?.requestOpenLink(source: source, request: request)
    }
    @available(*, deprecated, message: "SwiftTerm still asks for it.")
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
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
