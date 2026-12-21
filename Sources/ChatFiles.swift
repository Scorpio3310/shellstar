import SwiftUI
import AppKit
import Quartz
import UniformTypeIdentifiers

// Every file the conversation names is a link: a click opens it in the person's editor, at the line where the editor
// takes one, and its menu reveals it in Finder, shows it in Quick Look, copies its path or attaches it to the next
// message. A page of a server on this Mac opens in the browser beside the chat.

enum ChatFiles {
    /// The file a path names, absolute, from the home folder or in the project, when it is there.
    static func resolve(_ path: String, folder: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("\n"), trimmed.count <= 1024 else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded)
            : URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(expanded)
        return FileManager.default.fileExists(atPath: url.path) ? url.standardizedFileURL : nil
    }

    /// A path with a line after it, as models write them: "src/cart.ts:42" or "src/cart.ts:42:7". The line is nil
    /// without one.
    static func located(_ text: String) -> (path: String, line: Int?) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, let line = Int(parts[1]), line > 0,
              parts.count == 2 || Int(parts[2]) != nil else { return (text, nil) }
        return (String(parts[0]), line)
    }

    /// Whether inline code reads as a path: one word, with a slash or the extension of a file.
    static func looksLikePath(_ text: String) -> Bool {
        guard text.count >= 3, text.count <= 300, !text.contains(where: \.isWhitespace), !text.hasPrefix("-"),
              !text.contains("://"), !text.contains("("), !text.contains("=") else { return false }
        let (path, _) = located(text)
        let tail = (path as NSString).pathExtension
        return path.contains("/") || (1 ... 6).contains(tail.count) && tail.allSatisfy(\.isLetter)
    }

    static let scheme = "shellstar-file"
    /// The link a file has in the column's text: its path, and its line where one was named.
    static func link(_ url: URL, line: Int?) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.path = url.path
        if let line { parts.queryItems = [URLQueryItem(name: "line", value: String(line))] }
        return parts.url ?? url
    }
    /// The file and line of a link of the column's own.
    static func target(_ link: URL) -> (url: URL, line: Int?)? {
        guard link.scheme == scheme, let parts = URLComponents(url: link, resolvingAgainstBaseURL: false), !parts.path.isEmpty else { return nil }
        let line = parts.queryItems?.first { $0.name == "line" }?.value.flatMap(Int.init)
        return (URL(fileURLWithPath: parts.path), line)
    }
    /// The file a link names: one of the column's own, a `file:` URL, or a path in Markdown's link, as models write
    /// `[cart.ts](src/lib/cart.ts:42)`.
    static func file(_ link: URL, folder: String) -> (url: URL, line: Int?)? {
        if let found = target(link) { return found }
        if link.isFileURL { return FileManager.default.fileExists(atPath: link.path) ? (link, nil) : nil }
        guard link.scheme == nil else { return nil }
        let text = link.relativeString.removingPercentEncoding ?? link.relativeString
        let (path, line) = located(text)
        return resolve(path, folder: folder).map { ($0, line) }
    }

    /// Editors that open a file at a line by a link of their own, by the names `Editor` knows them by.
    static func lineLink(_ editor: String, path: String, line: Int) -> URL? {
        let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let query = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        let link: String? = switch Editor.name(editor) {
        case "Visual Studio Code": "vscode://file\(escaped):\(line)"
        case "Cursor": "cursor://file\(escaped):\(line)"
        case "Windsurf": "windsurf://file\(escaped):\(line)"
        case "Zed": "zed://file\(escaped):\(line)"
        case "Sublime Text": "subl://open?url=file://\(query)&line=\(line)"
        case "Nova": "nova://open?path=\(query)&line=\(line)"
        default: nil
        }
        return link.flatMap(URL.init(string:))
    }

    /// Whether a file is one to read in its own app rather than in an editor: a picture, a PDF, a movie. Never code,
    /// whatever the system takes it for.
    static func viewed(_ url: URL) -> Bool {
        guard !written(url), let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return [UTType.image, .pdf, .audiovisualContent].contains { type.conforms(to: $0) }
    }

    /// Code that the system takes for something else: TypeScript's `.ts` and `.mts` are MPEG transport streams to it,
    /// which QuickTime Player opens, and Elixir's `.exs` a Logic sampler instrument.
    static let mistaken: Set<String> = ["ts", "mts", "cts", "exs"]

    /// Whether a file opens as text even where the system would choose another app for it, or none: code it takes for
    /// something else, and a file of a kind it does not know, such as `.go`, `.rs`, `.vue` or a `Makefile`.
    static func written(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if mistaken.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return true }
        return type.isDynamic
    }

    /// The app that opens code where the person has no editor: the one the Mac opens source code with, else its plain
    /// text app, else TextEdit. Never the app the system would guess from the file's extension.
    @MainActor static func textApp() -> URL {
        let workspace = NSWorkspace.shared
        return workspace.urlForApplication(toOpen: .sourceCode) ?? workspace.urlForApplication(toOpen: .plainText)
            ?? URL(fileURLWithPath: "/System/Applications/TextEdit.app")
    }

    /// How a file opens where the person's editor does not take it. An agent writes the files a click opens, and what
    /// their names say in the conversation is the model's word, so a click never runs, installs or unpacks anything: that
    /// takes a second step of the person's, in Finder.
    enum Opening: Equatable {
        /// In the app the Mac opens its kind with: a document, a picture, a page.
        case app(UTType)
        /// As text: code, a script, a file of a kind the system does not know.
        case text
        /// Shown in Finder: a program, an installer, an archive, a profile, a link to elsewhere, or anything else.
        case finder
    }
    /// Kinds of documents that open in their own apps. Text does too, but for what is named below.
    private static let documents: [UTType] = [.image, .pdf, .audiovisualContent, .compositeContent, .spreadsheet, .presentation, .font,
                                              .database, .text]
    static func opening(_ url: URL) -> Opening {
        // An alias is a small file that opens another one. A link has been followed before (`open`).
        if (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true { return .finder }
        if written(url) { return .text }
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return .text }
        // The Terminal app runs a script it is given, and Script Editor a compiled one, which is no text.
        if type.conforms(to: .script) { return url.pathExtension.lowercased() == "scpt" ? .finder : .text }
        if type.conforms(to: .executable) || type.conforms(to: .archive) || type.conforms(to: .internetLocation) { return .finder }
        // Text to the system, but opening one asks to install it, or to run it as a shortcut.
        if ["com.apple.mobileconfig", "com.apple.shortcuts.workflow-file"].contains(type.identifier) { return .finder }
        if type.conforms(to: .propertyList) { return .text }
        return documents.contains { type.conforms(to: $0) } ? .app(type) : .finder
    }

    /// Opens a file as `opening` says. The app is named, by the file's kind: a file can carry a note of its own about
    /// which app is to open it (`com.apple.LaunchServices.OpenWith`), which the system would follow.
    @MainActor private static func fallback(_ url: URL) {
        var app = textApp()
        switch opening(url) {
        case .finder: return reveal(url)
        case .text: break
        case .app(let type):
            guard let own = NSWorkspace.shared.urlForApplication(toOpen: type) else { return reveal(url) }
            app = own
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens the file in the person's editor, at the line where it takes one, or in the app that opens it. Code goes
    /// to the editor, or to the text app where there is none (`written`). A link in the project opens as the file it
    /// leads to: `notes.md` may lead to a script.
    @MainActor static func open(_ url: URL, line: Int? = nil, editor: String?) {
        let url = url.resolvingSymlinksInPath()
        var directory: ObjCBool = false
        let folder = FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
        guard let editor, !viewed(url), !folder else {
            if folder { reveal(url) } else { fallback(url) }
            return
        }
        if let line, let link = lineLink(editor, path: url.path, line: line), NSWorkspace.shared.open(link) { return }
        let path = url.path
        Task {
            if await !Editor.open(path, with: editor) { fallback(URL(fileURLWithPath: path)) }
        }
    }

    @MainActor static func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    @MainActor static func quickLook(_ url: URL) { ChatQuickLook.shared.show(url) }

    /// Whether an address is a page of a server on this Mac, which the browser beside the chat opens.
    static func local(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "[::1]" || host == "::1" || host == "0.0.0.0" || host.hasSuffix(".localhost")
    }

    /// The path as the column shows it: in the project, from the project's folder.
    static func shown(_ url: URL, folder: String) -> String {
        url.path.hasPrefix(folder + "/") ? String(url.path.dropFirst(folder.count + 1)) : (url.path as NSString).abbreviatingWithTildeInPath
    }
}

/// Quick Look's panel for a file of the conversation.
@MainActor
final class ChatQuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = ChatQuickLook()
    private var url: URL?

    func show(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { 1 }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { url as NSURL? }
    }
}

/// What the conversation does with a file or an address the person clicks.
struct ChatLinks {
    let folder: String
    /// The person's editor, by its name or path (`Editor`). Nil: the app that opens the file.
    var editor: String? = nil
    /// Opens a page of a server on this Mac in the browser beside the chat. False where there is none, and the
    /// default browser opens it.
    var local: @MainActor (URL) -> Bool = { _ in false }
    /// Puts a file with the next message. Nil where there is no composer.
    var attach: (@MainActor (URL) -> Void)? = nil

    /// Asks before an address opens in the app that takes its kind.
    var ask: @MainActor (URL) -> Bool = { ChatLinks.confirm($0) }
    /// Opens an address in the app that takes its kind.
    var leave: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Opens a file, at a line, in the person's editor or the app that opens it.
    var show: @MainActor (URL, Int?, String?) -> Void = { ChatFiles.open($0, line: $1, editor: $2) }

    /// Opens what a link names: a file, a page, an address to write to. Any other address, which an app would act on, is
    /// asked about first. Always takes the link: what it leaves, the text view would open itself, whatever it is.
    @MainActor @discardableResult
    func open(_ link: URL) -> Bool {
        if let found = ChatFiles.file(link, folder: folder) {
            show(found.url, found.line, editor)
            return true
        }
        // A file that is not there, or a path in words that name none.
        guard let scheme = link.scheme?.lowercased(), !link.isFileURL, scheme != ChatFiles.scheme else { return true }
        if scheme == "http" || scheme == "https" {
            if !(ChatFiles.local(link) && local(link)) { leave(link) }
        } else if scheme == "mailto" || ask(link) {
            leave(link)
        }
        return true
    }

    /// "Open this address in Terminal?", with the whole of it: what the link is called is the model's word.
    @MainActor static func confirm(_ link: URL) -> Bool {
        let app = NSWorkspace.shared.urlForApplication(toOpen: link)
        let alert = NSAlert()
        alert.messageText = question(app: app.map { FileManager.default.displayName(atPath: $0.path) })
        alert.informativeText = ChatMarks.shown(link.absoluteString)
        guard app != nil else {
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return false
        }
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Open")
        return alert.runModal() == .alertSecondButtonReturn
    }
    static func question(app: String?) -> String {
        guard let app else { return "No app on this Mac opens this address." }
        return "Open this address in \(app.hasSuffix(".app") ? String(app.dropLast(4)) : app)?"
    }

    /// The menu's items for a file, for a text view's menu.
    @MainActor func items(_ url: URL, line: Int?) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        func add(_ title: String, _ action: @escaping @MainActor () -> Void) { items.append(ChatMenuAction.item(title, action)) }
        add(line.map { "Open at Line \($0)" } ?? "Open") { ChatFiles.open(url, line: line, editor: editor) }
        add("Reveal in Finder") { ChatFiles.reveal(url) }
        add("Quick Look") { ChatFiles.quickLook(url) }
        items.append(.separator())
        add("Copy Path") { ChatCopy.put(url.path) }
        if url.path.hasPrefix(folder + "/") { add("Copy Relative Path") { ChatCopy.put(ChatFiles.shown(url, folder: folder)) } }
        if let attach {
            items.append(.separator())
            add("Attach to Message") { attach(url) }
        }
        return items
    }
}

/// A menu item that runs a closure.
@MainActor
final class ChatMenuAction: NSObject {
    private let action: @MainActor () -> Void
    private init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @objc private func run(_ sender: Any?) { action() }

    static func item(_ title: String, _ action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let target = ChatMenuAction(action)
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = target
        // A menu item holds its target weakly.
        item.representedObject = target
        return item
    }
}

extension EnvironmentValues {
    /// What a click on a file or an address in the column does. Nil outside a conversation: links open as anywhere.
    @Entry var chatLinks: ChatLinks? = nil
}

/// A file's menu in SwiftUI: Open, Reveal in Finder, Quick Look, Copy Path and Attach to Message.
struct ChatFileMenu: View {
    let url: URL
    var line: Int? = nil
    @Environment(\.chatLinks) private var links

    var body: some View {
        Button(line.map { "Open at Line \($0)" } ?? "Open") { ChatFiles.open(url, line: line, editor: links?.editor) }
        Button("Reveal in Finder") { ChatFiles.reveal(url) }
        Button("Quick Look") { ChatFiles.quickLook(url) }
        Divider()
        Button("Copy Path") { ChatCopy.put(url.path) }
        if let folder = links?.folder, url.path.hasPrefix(folder + "/") {
            Button("Copy Relative Path") { ChatCopy.put(ChatFiles.shown(url, folder: folder)) }
        }
        if let attach = links?.attach {
            Divider()
            Button("Attach to Message") { attach(url) }
        }
    }
}

/// A path that opens its file, underlined under the pointer, with the file's menu. A path that names no file is text.
struct ChatPathLink: View {
    let path: String
    /// What it says: the path, shortened as the column shortens paths.
    var shown: String? = nil
    var line: Int? = nil
    @Environment(\.chatLinks) private var links
    @State private var over = false

    var body: some View {
        let label = shown ?? path
        if let links, let url = ChatFiles.resolve(path, folder: links.folder) {
            Button {
                ChatFiles.open(url, line: line, editor: links.editor)
            } label: {
                Text(label).underline(over)
            }
            .buttonStyle(.plain)
            .onHover { over = $0 }
            .help(line.map { "Open \(url.lastPathComponent) at line \($0)" } ?? "Open \(url.lastPathComponent)")
            .contextMenu { ChatFileMenu(url: url, line: line) }
        } else {
            Text(label)
        }
    }
}
