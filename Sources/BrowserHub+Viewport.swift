import Foundation

// The size a chat's page is laid out at, as the agent asks for it.
extension BrowserHub {
    /// `resize`: a device by name, a width and height, or `fit`. Works before any page is open.
    func resize(_ arguments: BrowserArguments, _ chat: OpenChat, _ record: Record?, _ say: Speech) async throws -> Outcome {
        // A width alone keeps the height the page has.
        let current = Int((record?.page.viewport.height ?? BrowserTab.standardSize.height).rounded())
        let wanted = try Self.viewport(arguments, height: current)
        let fresh = groups[chat.id]?.order.isEmpty ?? true
        let record = record ?? agentTab(chat)
        let tab = record.tab, page = record.page
        // The person sees the agent's browser from its first step on, as with a first page.
        if fresh { shown.insert(chat.id) }
        let summary = wanted.size == nil ? "Fitted the page to the pane" : "Resized to \(wanted.label)"
        // Fit is the pane's size while it shows; while it is hidden, that of the tab's own window, which is not the one the person will see.
        let hidden = !shown.contains(chat.id)
        guard page.url != nil else {
            let already = tab.layout == wanted
            tab.resize(wanted)
            return Outcome("\(Self.laidOut(wanted, page, already: already, hidden: hidden)) No page is open yet: open one with \(say.tool(.open)).",
                           step: already ? nil : summary, record: record)
        }
        guard tab.layout != wanted else {
            return Outcome(Self.laidOut(wanted, page, already: true, hidden: hidden), record: record)
        }
        let mark = mark(record)
        tab.resize(wanted)
        // The page lays itself out again, and may change what it shows: give its own code a moment.
        let text = await finish(record, mark, settle: Self.short,
                                done: Self.laidOut(wanted, page, already: false, hidden: hidden), measure: true, say: say)
        return Outcome(text, step: summary, record: record)
    }

    /// The line `status` adds about the page's size. Nil while it fits the pane.
    func viewportLine(_ record: Record) -> String? {
        let layout = record.tab.layout
        guard layout.size != nil else { return nil }
        return "The page is laid out at \(layout.label), not the pane's size."
    }

    /// The size the agent asked for: a device, else a width and a height, else words that say how to ask.
    nonisolated static func viewport(_ arguments: BrowserArguments, height: Int? = nil) throws -> BrowserViewport {
        if let device = word(arguments.device) {
            guard let named = BrowserViewport.named(device) else {
                throw Stop(.badRequest, "\(quoted(device, 30)) is not a size the browser knows. \(sizesHelp)")
            }
            return named
        }
        switch (arguments.width, arguments.height ?? arguments.width.flatMap { _ in height }) {
        case let (width?, height?):
            guard let sized = BrowserViewport.sized(width: width, height: height) else {
                throw Stop(.badRequest, "\(width) × \(height) cannot be laid out: width and height are each from \(limits) CSS pixels. \(sizesHelp)")
            }
            return sized
        case (nil, nil):
            throw Stop(.badRequest, "Say what size to lay the page out at. \(sizesHelp)")
        default:
            throw Stop(.badRequest, "Give both width and height, not one of them. \(sizesHelp)")
        }
    }
    /// The devices, the limits and fit, in one sentence a small model can act on.
    nonisolated static var sizesHelp: String {
        let names = BrowserViewport.devices.map { "\($0.id) (\(BrowserViewport.numbers($0.size)))" }.joined(separator: ", ")
        return "Name a device: \(names); or give width and height in CSS pixels, each from \(limits); or fit for the pane's own size."
    }
    private nonisolated static var limits: String { "\(Int(BrowserViewport.smallest)) to \(Int(BrowserViewport.largest))" }

    /// What the reply says first: where the page is laid out now.
    private static func laidOut(_ layout: BrowserViewport, _ page: any Page, already: Bool, hidden: Bool = false) -> String {
        guard layout.size != nil else {
            // Hidden, the page is in a window of the browser's own, of no size the person will see.
            guard !hidden else {
                return already ? "The page fits the pane already: it takes the pane's size when the pane shows."
                    : "The page fits the pane again: it takes the pane's size when the pane shows."
            }
            let size = page.viewport
            let numbers = size.width > 0 && size.height > 0 ? " (\(BrowserViewport.numbers(size)))" : ""
            return already ? "The page fits the pane already\(numbers)." : "The page fits the pane again\(numbers)."
        }
        return already ? "The page is laid out at \(layout.label) already." : "The page is laid out at \(layout.label) now."
    }
}
