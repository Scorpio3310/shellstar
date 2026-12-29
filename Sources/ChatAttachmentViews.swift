import SwiftUI
import AppKit
import ImageIO
import QuickLook
import UniformTypeIdentifiers

// What goes with a message, as the Chat view shows it: chips over the composer's text (pictures as thumbnails, other
// files with their icon, name and size, elements pointed at in the browser with their picture, what they are and
// where), and the same in the person's bubble once sent. A click opens one in Quick Look. Pasting and dropping add them
// (`ChatAttachmentHandling`); ChatAttachment.swift makes them ready and says how they go.

/// The chips over the composer's text, and what there is to say about them: that the model can't see pictures, or why
/// one could not be added.
struct ChatAttachmentTray: View {
    let conversation: ChatSessionController
    @State private var preview: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What may have moved the lines of the notes since they were looked up.
    private struct Changes: Equatable {
        var notes: [UUID], turns: Int, stamp: Int, reverted: Int
    }

    var body: some View {
        let attachments = conversation.attachments, notes = attachments.compactMap(\.note)
        let pictured = attachments.contains { $0.kind == .image || ($0.kind == .element && !$0.path.isEmpty) }
        let blindness = pictured ? conversation.blindness : nil, blind = blindness != nil
        if !attachments.isEmpty || conversation.attachmentNote != nil {
            VStack(alignment: .leading, spacing: 6) {
                if !attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(attachments) { attachment in
                                ChatAttachmentChip(attachment: attachment, blind: blind, folder: conversation.folder, harness: notes.isEmpty ? "" : Harness.named(conversation.harness).name,
                                                   open: { if let note = attachment.note { conversation.write(note.id, chip: true) } else { preview = ChatAttachmentChip.file(attachment) } },
                                                   remove: { withAnimation(ChatMotion.snappy) { conversation.detach(attachment.id) } })
                                    .modifier(ChatNotePopover(conversation: conversation, note: attachment.note))
                                    .transition(ChatMotion.chip(reduced: reduceMotion))
                            }
                        }
                        // Room for the remove buttons over the chips' corners.
                        .padding(.top, 7).padding(.trailing, 7)
                    }
                    .scrollClipDisabled()
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: attachments.map(\.id))
                }
                if let blindness {
                    ChatAttachmentNote(symbol: "eye.slash", text: blindness, warning: true)
                }
                if let copying = conversation.copying {
                    ChatAttachmentNote(symbol: "doc.on.doc", text: copying, warning: false)
                }
                if let note = conversation.attachmentNote {
                    ChatAttachmentNote(symbol: "exclamationmark.triangle.fill", text: note, warning: false) { conversation.attachmentNote = nil }
                }
            }
            .quickLookPreview($preview, in: attachments.compactMap(ChatAttachmentChip.file))
            .task(id: Changes(notes: notes.map(\.id), turns: conversation.turns.count, stamp: notes.isEmpty ? 0 : conversation.undo.stamp, reverted: conversation.reverted.count)) { await conversation.lookUpNotes() }
            // Back from an editor, where the file may have been changed.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await conversation.lookUpNotes() } }
        }
    }
}

/// The person's words about the attachments.
enum ChatAttachmentWords {
    /// Under the chips while the chosen model can't see pictures.
    static func blind(_ model: String) -> String {
        (model.isEmpty ? "This model" : model) + " can't see pictures. They go as their file paths."
    }
    /// For a harness that takes no pictures with a message.
    static func unpictured(_ harness: String) -> String { harness + " takes no pictures. They go as their file paths." }
    /// For a harness that gives pictures only to a model known to see them.
    static func withheld(_ harness: String) -> String {
        harness + " gives pictures only to a model known to see them. They go as their file paths."
    }
    /// For one that may ask another service what is in them, while nobody knows whether the chat's model sees.
    static func elsewhere(_ harness: String) -> String { harness + " could show these to another service. They go as their file paths." }
    /// For one that gives them only to models it knows itself.
    static func unlisted(_ harness: String) -> String { harness + " gives pictures only to models on its own list. They go as their file paths." }
    /// What a chip says to VoiceOver: what it is, and of a picture the model can't see, that it is not shown.
    static func spoken(_ attachment: ChatAttachment, blind: Bool = false) -> String {
        let said = switch attachment.kind {
        case .image: "Picture " + attachment.title
        case .file: "File " + attachment.title + ", " + detail(attachment.path)
        case .element: "Element " + attachment.title + (attachment.element.map { $0.host.isEmpty ? "" : " on " + $0.host } ?? "")
        case .note: attachment.note.map { "Note on " + $0.spoken + ": " + $0.words } ?? ""
        }
        return blind && !attachment.path.isEmpty && attachment.kind != .file ? said + ", not shown to the model" : said
    }
    /// What VoiceOver says once a paste or a drop added them: "Added 2 pictures and a file".
    static func added(_ attachments: [ChatAttachment]) -> String {
        if attachments.count == 1, let one = attachments.first { return one.kind == .note ? "Note added" : "Added " + spoken(one) }
        let pictures = attachments.count(where: { $0.kind == .image }), elements = attachments.count(where: { $0.kind == .element }), notes = attachments.count(where: { $0.kind == .note })
        let files = attachments.count - pictures - elements - notes
        func count(_ n: Int, _ one: String) -> String? { n == 0 ? nil : n == 1 ? "a " + one : "\(n) \(one)s" }
        let parts = [count(pictures, "picture"), count(files, "file"), count(elements, "element"), count(notes, "note")].compactMap { $0 }
        return "Added " + (parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1] : parts.joined())
    }
    /// What shows over an element's chip: what it is, its ref and selector, and its page.
    static func details(_ element: ChatElement) -> String {
        var lines = [element.label]
        let found = [element.ref.map { "Ref " + $0 }, element.selector.map { "Selector " + $0 }].compactMap { $0 }
        if !found.isEmpty { lines.append(found.joined(separator: " · ")) }
        if !element.page.isEmpty { lines.append(element.page) }
        return lines.joined(separator: "\n")
    }
    /// "PDF · 1.2 MB", "Folder".
    static func detail(_ path: String) -> String {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory) else { return "Not on disk" }
        if directory.boolValue { return "Folder" }
        let kind = (path as NSString).pathExtension.uppercased()
        let bytes = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? nil
        return [kind.isEmpty ? "File" : kind, bytes.map(ChatAttachments.size)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A line under the chips.
struct ChatAttachmentNote: View {
    let symbol: String
    let text: String
    let warning: Bool
    /// A way out after the words, such as the small-context note's Choose Model….
    var choice: (title: String, act: () -> Void)? = nil
    var dismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol).foregroundStyle(warning ? AnyShapeStyle(ChatInk.warning) : AnyShapeStyle(ChatInk.secondary))
            Text(text).fixedSize(horizontal: false, vertical: true)
            if choice != nil || dismiss != nil { Spacer(minLength: 4) }
            if let choice {
                // In the accent colour, as a link is: the line around it is grey.
                Button(choice.title, action: choice.act).buttonStyle(.link).foregroundStyle(.tint).fixedSize()
            }
            if let dismiss {
                Button("Dismiss", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).imageScale(.small)
            }
        }
        .font(.caption).foregroundStyle(ChatInk.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if let choice { Button(choice.title, action: choice.act) }
            if let dismiss { Button("Dismiss", action: dismiss) }
        }
    }
}

/// One attachment on the composer: a picture's thumbnail, a file's icon, name and size, or an element's picture with
/// what it is and where. A click opens it in Quick Look; the button on its corner takes it off.
struct ChatAttachmentChip: View {
    let attachment: ChatAttachment
    /// The model can't see pictures: a picture says so.
    var blind = false
    /// The chat's folder and its harness's name, for a note.
    var folder = ""
    var harness = ""
    var open: () -> Void
    var remove: (() -> Void)?

    static let side: CGFloat = 56

    /// The file Quick Look opens: the picture, the file, the element's picture.
    static func file(_ attachment: ChatAttachment) -> URL? {
        attachment.path.isEmpty ? nil : URL(fileURLWithPath: attachment.path)
    }

    var body: some View {
        Button(action: open) { face }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(ChatAttachmentWords.spoken(attachment, blind: blind || attachment.blind))
            .accessibilityHint(attachment.kind == .note ? "Changes it" : attachment.path.isEmpty ? "" : "Opens it in Quick Look")
            .accessibilityActions { if let remove { Button("Remove", action: remove) } }
            // Over it, with a name of its own: what is said of the chip above is not said of this button.
            .overlay(alignment: .topTrailing) {
                if let remove {
                    Button(action: remove) {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(ChatInk.secondary)
                            .frame(width: 18, height: 18)
                            .background(ChatColumn.card, in: Circle())
                            .overlay(Circle().strokeBorder(ChatColumn.line))
                            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .offset(x: 6, y: -6)
                    .help("Remove")
                    .accessibilityLabel("Remove " + attachment.title)
                }
            }
            // Delete takes off the chip that has the keyboard, as in a list.
            .onDeleteCommand(perform: remove)
    }

    private var help: String {
        switch attachment.kind {
        case .element: attachment.element.map(ChatAttachmentWords.details) ?? attachment.title
        case .note: attachment.note.map { $0.details(folder, harness: harness) } ?? attachment.title
        case .image where blind: attachment.title + "\nThe model can't see pictures: it gets the file's path."
        default: attachment.title
        }
    }

    @ViewBuilder private var face: some View {
        switch attachment.kind {
        case .image:
            ChatThumbnail(path: attachment.path, edge: 160)
                .frame(width: Self.side, height: Self.side)
                .clipShape(RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous).strokeBorder(ChatColumn.line))
                .overlay(alignment: .bottomLeading) { if blind { ChatBlindMark().padding(4) } }
        case .file:
            card {
                Image(nsImage: NSWorkspace.shared.icon(forFile: attachment.path)).resizable().interpolation(.high)
                    .frame(width: 34, height: 34)
            } words: {
                Text(attachment.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(ChatAttachmentWords.detail(attachment.path)).font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(1)
            }
        case .element:
            card {
                ChatThumbnail(path: attachment.path, edge: 120, fill: false, symbol: "scope")
                    .frame(width: 40, height: 40)
                    .background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).strokeBorder(ChatColumn.line))
                    .overlay(alignment: .bottomLeading) { if blind && !attachment.path.isEmpty { ChatBlindMark().offset(x: -3, y: 3) } }
            } words: {
                Text(attachment.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail)
                HStack(spacing: 3) {
                    Image(systemName: "scope").foregroundStyle(.tint)
                    Text(attachment.element?.host ?? "").lineLimit(1).truncationMode(.middle)
                }
                .font(.caption).foregroundStyle(ChatInk.secondary)
            }
        case .note:
            card {
                Image(systemName: "text.bubble").font(.system(size: 16)).foregroundStyle(.tint)
                    .frame(width: 40, height: 40)
                    .background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).strokeBorder(ChatColumn.line))
            } words: {
                Text(attachment.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(attachment.note.map { $0.words.split(whereSeparator: \.isNewline).joined(separator: " ") } ?? "").font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.tail)
            }
        }
    }

    private func card(@ViewBuilder _ tile: () -> some View, @ViewBuilder words: () -> some View) -> some View {
        HStack(spacing: 9) {
            tile()
            VStack(alignment: .leading, spacing: 2) { words() }
        }
        .padding(.leading, 9).padding(.trailing, 13)
        .frame(height: Self.side)
        .frame(maxWidth: 240, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous).strokeBorder(ChatColumn.line))
        .contentShape(RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
    }
}

/// On a picture the model can't see.
struct ChatBlindMark: View {
    var body: some View {
        Image(systemName: "eye.slash.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
            .frame(width: 17, height: 17)
            .background(ChatColumn.asking, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1))
            .accessibilityLabel("Not shown to the model")
    }
}

/// A picture made small, filling its frame or fitting in it. One that is gone shows a symbol in its place.
struct ChatThumbnail: View {
    let path: String
    /// The longest side wanted, in pixels.
    let edge: Int
    var fill = true
    var symbol = "photo"

    var body: some View {
        if let image = ChatThumbnails.image(path, edge: edge) {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: fill ? .fill : .fit)
        } else {
            ZStack {
                Rectangle().fill(ChatColumn.inset)
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(.tertiary)
            }
        }
    }
}

/// Thumbnails, made once each: a picture of the conversation is drawn again with every change of it.
@MainActor enum ChatThumbnails {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ path: String, edge: Int) -> NSImage? {
        guard !path.isEmpty else { return nil }
        let key = "\(edge)@\(path)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: edge]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: picture, size: NSSize(width: picture.width, height: picture.height))
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: In the person's bubble

/// What went with a message, over its bubble: its pictures, each in one size of box, then files and elements as chips.
/// A click opens them in Quick Look.
struct ChatSentAttachments: View {
    let attachments: [ChatAttachment]
    @State private var preview: URL?

    /// Every picture in a bubble fits this box, its shape kept, whether it went alone or with others.
    static let one = CGSize(width: 240, height: 160)

    var body: some View {
        let pictures = attachments.filter { $0.kind == .image }, others = attachments.filter { $0.kind != .image }
        VStack(alignment: .trailing, spacing: 6) {
            if !pictures.isEmpty {
                ChatTrailingFlow(spacing: 6) {
                    ForEach(pictures) { picture in
                        Button { preview = ChatAttachmentChip.file(picture) } label: { large(picture) }
                        .buttonStyle(.plain)
                        .help(picture.title)
                        .accessibilityLabel(ChatAttachmentWords.spoken(picture, blind: picture.blind))
                        .accessibilityHint("Opens it in Quick Look")
                    }
                }
            }
            if !others.isEmpty {
                ChatTrailingFlow(spacing: 6) {
                    ForEach(others) { attachment in
                        ChatAttachmentChip(attachment: attachment, blind: attachment.blind, open: { preview = ChatAttachmentChip.file(attachment) }, remove: nil)
                    }
                }
            }
        }
        .quickLookPreview($preview, in: attachments.compactMap(ChatAttachmentChip.file))
    }

    /// A picture within `one`, in its own shape.
    private func large(_ picture: ChatAttachment) -> some View {
        let image = ChatThumbnails.image(picture.path, edge: 640)
        let size = image.map { Self.fit($0.size, in: Self.one) } ?? CGSize(width: 120, height: 90)
        return ChatThumbnail(path: picture.path, edge: 640)
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous).strokeBorder(ChatColumn.line))
            .overlay(alignment: .bottomLeading) { if picture.blind { ChatBlindMark().padding(6) } }
    }

    /// A picture's size within a box, its shape kept, never larger than it is, and not so thin that it can't be seen.
    static func fit(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: 120, height: 90) }
        let scale = min(1, box.width / size.width, box.height / size.height)
        return CGSize(width: max(48, (size.width * scale).rounded()), height: max(48, (size.height * scale).rounded()))
    }
}

/// Views in rows that wrap, each row against the trailing edge, as the bubble they go with.
struct ChatTrailingFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.maxX - row.width
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(_ most: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= most {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}

// MARK: Pasting, dropping and the model's sight

/// On the composer: ⌘V of a picture or of files copied in the Finder adds them, as does a drop of either, which the
/// composer shows it takes; the model's sight follows the model chosen; and Point at Element gives the keyboard back.
struct ChatAttachmentHandling: ViewModifier {
    let state: PickerState
    let conversation: ChatSessionController
    var focused: FocusState<Bool>.Binding
    @State private var paste = ChatPasteMonitor()
    @State private var dropping = false

    func body(content: Content) -> some View {
        // The list of the engine the chat runs on, which may be another one than the window's.
        let chat = state.terminals.chats.first { $0.conversation === conversation }
        let vision = ChatAttachments.vision(of: conversation.model, in: (chat.map(state.catalog(of:)) ?? state.catalog).models)
        content
            .overlay {
                if dropping {
                    ZStack {
                        RoundedRectangle(cornerRadius: ChatRadius.composer, style: .continuous).fill(Color.accentColor.opacity(0.07))
                        RoundedRectangle(cornerRadius: ChatRadius.composer, style: .continuous).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        Label("Add to the Message", systemImage: "paperclip").font(.callout.weight(.medium)).foregroundStyle(.tint)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(ChatColumn.page, in: Capsule())
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: dropping)
            // Over the text field too, whose editor would take a file as its path: words still go to the field.
            .overlay { ChatDropCatcher(conversation: conversation, dropping: $dropping, paste: paste) }
            .onChange(of: vision, initial: true) { conversation.vision = vision }
            .onChange(of: focused.wrappedValue, initial: true) { paste.focused = focused.wrappedValue }
            .onReceive(NotificationCenter.default.publisher(for: ChatAttachments.focusing)) { note in
                if (note.object as AnyObject?) === conversation { focused.wrappedValue = true }
            }
            // The detail area shows one chat at a time, and this view stays for the next chat shown: the paste follows
            // the chat it shows now, and only while it is the shown one.
            .onChange(of: ObjectIdentifier(conversation), initial: true) { paste.start(conversation) }
            .onAppear {
                let terminals = state.terminals
                // With no chat shown it is a project's page, and the chat that is written there.
                paste.shown = { [weak terminals] conversation in
                    guard let shown = terminals?.shown else { return conversation.page != nil }
                    return shown.conversation === conversation
                }
                paste.start(conversation)
            }
            .onDisappear { paste.stop() }
    }
}

/// Takes what is dropped on the composer, in front of everything in it. The text field's editor takes files, links and
/// pictures as words, and a drop goes to the frontmost view that takes its kinds: this one takes those kinds and not
/// words, so a file goes with the message and words dragged from elsewhere into the text. Clicks go through it.
struct ChatDropCatcher: NSViewRepresentable {
    let conversation: ChatSessionController
    @Binding var dropping: Bool
    /// The composer's paste, told which window the composer is in.
    var paste: ChatPasteMonitor? = nil

    final class Catcher: NSView {
        var conversation: ChatSessionController?
        var dropping: (Bool) -> Void = { _ in }
        weak var paste: ChatPasteMonitor?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            paste?.window = window
        }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            let takes = conversation != nil && ChatAttachments.takes(sender.draggingPasteboard)
            dropping(takes)
            return takes ? .copy : []
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { dropping(false) }
        override func draggingEnded(_ sender: NSDraggingInfo) { dropping(false) }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            dropping(false)
            guard let conversation else { return false }
            return ChatAttachments.take(sender.draggingPasteboard, into: conversation)
        }
    }

    func makeNSView(context: Context) -> Catcher {
        let catcher = Catcher()
        catcher.registerForDraggedTypes(ChatAttachments.dropped)
        return catcher
    }
    func updateNSView(_ catcher: Catcher, context: Context) {
        catcher.conversation = conversation
        catcher.paste = paste
        paste?.window = catcher.window
        let dropping = $dropping
        catcher.dropping = { if dropping.wrappedValue != $0 { dropping.wrappedValue = $0 } }
    }
}

extension View {
    /// See `ChatAttachmentHandling`.
    func chatAttachments(state: PickerState, conversation: ChatSessionController, focused: FocusState<Bool>.Binding) -> some View {
        modifier(ChatAttachmentHandling(state: state, conversation: conversation, focused: focused))
    }
}

/// ⌘V while the composer has the keyboard: a picture or copied files go with the message, and words into the text as
/// ever. The text field's own paste takes words only, so the key is looked at before it gets there.
@MainActor final class ChatPasteMonitor {
    var focused = false
    /// The conversation of the chat the composer shows now.
    private(set) weak var conversation: ChatSessionController?
    /// The composer's window. A paste goes to the composer only from there, and only while it is the key window: not
    /// from Settings or another window, whose own field has the keyboard then.
    weak var window: NSWindow?
    /// Whether a conversation is the shown chat's. The composer of one that is not shown takes no paste, whatever its
    /// focus said last.
    var shown: (ChatSessionController) -> Bool = { _ in true }
    private var monitor: Any?
    /// The pasteboard read, for the checks.
    var pasteboard: () -> NSPasteboard = { .general }

    /// Pastes go to `conversation` from now on: the composer shows its chat.
    func start(_ conversation: ChatSessionController) {
        self.conversation = conversation
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.takes(event) == true } ? nil : event
        }
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Whether the key is a paste this takes, which it then does.
    func takes(_ event: NSEvent) -> Bool {
        guard focused, let conversation, shown(conversation), ChatAttachments.pastes(event),
              Self.meant(pressed: event.window, composer: window), let paste = ChatAttachments.paste(from: pasteboard()) else { return false }
        switch paste {
        case .files(let urls): ChatAdding.add(to: conversation) { await conversation.attach(urls) }
        case .picture(let data): ChatAdding.add(to: conversation) { await conversation.attach(picture: data) }
        }
        return true
    }

    /// Whether a key pressed in the window `pressed` is for a composer in `composer`: the same window, and the key one.
    /// A composer that is in no window takes a key that came from none, as the checks send it.
    static func meant(pressed: NSWindow?, composer: NSWindow?) -> Bool {
        pressed === composer && composer?.isKeyWindow != false
    }
}

extension ChatAttachments {
    /// ⌘V, with no other modifier.
    static func pastes(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "v"
    }

    /// The sight of the chat's model, by its id or alias in the engine's list. The one place it is decided: the model's
    /// profile (`ModelProfile`), what the engine says and else what its family does.
    static func vision(of model: String, in models: [Model]) -> ChatVision {
        let listed = models.first { $0.id == model || (!$0.alias.isEmpty && $0.alias == model) }
        return ChatVision(ModelProfile(id: listed?.id ?? model, traits: listed?.traits ?? ModelTraits(), context: listed?.limit).vision.value)
    }

    /// The kinds of a drop the composer takes: files (by both their names, as the Finder gives them), files still to be
    /// written (a screenshot's thumbnail, a picture from Photos), and pictures that come without a file, as from a
    /// browser's page.
    static let dropped: [NSPasteboard.PasteboardType] = {
        let files = [NSPasteboard.PasteboardType.fileURL, NSPasteboard.PasteboardType("NSFilenamesPboardType")]
        let promised = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        return files + promised + pictures
    }()
    static let pictures: [NSPasteboard.PasteboardType] = [.png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .tiff,
                                                          NSPasteboard.PasteboardType(UTType.heic.identifier),
                                                          NSPasteboard.PasteboardType(UTType.webP.identifier)]

    /// Whether a drop holds anything the composer takes.
    @MainActor static func takes(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self]) || pasteboard.availableType(from: pictures) != nil
    }

    /// A drop on the composer, added to its attachments: files, then files written for it, then a picture without one.
    @MainActor static func take(_ pasteboard: NSPasteboard, into conversation: ChatSessionController) -> Bool {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let promised = files.isEmpty ? pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? [] : []
        let picture = files.isEmpty && promised.isEmpty ? pasteboard.availableType(from: pictures).flatMap { pasteboard.data(forType: $0) } : nil
        guard !files.isEmpty || !promised.isEmpty || picture != nil else { return false }
        ChatAdding.add(to: conversation) {
            if !files.isEmpty { await conversation.attach(files) }
            if !promised.isEmpty { await conversation.attach(await received(promised)) }
            if let picture { await conversation.attach(picture: picture, named: "Dropped Image") }
        }
        return true
    }

    /// Files another app writes for a drop, in a folder of their own among the attachments.
    @MainActor private static func received(_ promises: [NSFilePromiseReceiver]) async -> [URL] {
        let folder = ChatAttachments.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? BrowserHub.guarded(ChatAttachments.folder)) != nil, (try? BrowserHub.guarded(folder)) != nil else { return [] }
        var urls: [URL] = []
        for promise in promises {
            for await url in written(promise, into: folder) { urls.append(url) }
        }
        return urls
    }

    @MainActor private static func written(_ promise: NSFilePromiseReceiver, into folder: URL) -> AsyncStream<URL> {
        AsyncStream { stream in
            var left = max(1, promise.fileNames.count)
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { url, error in
                if error == nil { stream.yield(url) }
                left -= 1
                if left == 0 { stream.finish() }
            }
        }
    }
}
