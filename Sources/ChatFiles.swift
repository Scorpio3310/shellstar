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

    /// Opens a file of code in the text app, or any other file in the app that opens it.
    @MainActor private static func fallback(_ url: URL) {
        guard written(url) else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: textApp(), configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens the file in the person's editor, at the line where it takes one, or in the app that opens it. Code goes
    /// to the editor, or to the text app where there is none (`written`).
    @MainActor static func open(_ url: URL, line: Int? = nil, editor: String?) {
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

    /// Opens what a link names. Returns whether it was one the conversation knows: a file, or an address.
    @MainActor @discardableResult
    func open(_ link: URL) -> Bool {
        if let found = ChatFiles.file(link, folder: folder) {
            ChatFiles.open(found.url, line: found.line, editor: editor)
            return true
        }
        guard let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        if ChatFiles.local(link), local(link) { return true }
        NSWorkspace.shared.open(link)
        return true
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
