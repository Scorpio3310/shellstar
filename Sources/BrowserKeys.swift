import SwiftUI
import WebKit

// ⌘R, ⌘F, ⌘+, ⌘− and ⌘0 while the keyboard is in the browser's page, its address or its find bar: they are the page's
// then, as in any browser. Anywhere else they are the window's, the terminal's or the conversation's, as ever.

/// The bar that looks for words in the page of a chat's front tab.
struct BrowserFind: Equatable, Sendable {
    var query = ""
    /// Goes up each time ⌘F asks for the field.
    var asked = 0
    /// The page does not have the words.
    var missing = false
}

extension BrowserHub {
    /// Safari's steps.
    static let zooms: [CGFloat] = [0.5, 0.75, 0.85, 1, 1.15, 1.25, 1.5, 1.75, 2, 2.5, 3]
    /// The zoom one step up or down from `now`, or its own size at 0. Nil at either end.
    static func zoom(_ now: CGFloat, _ step: Int) -> CGFloat? {
        if step == 0 { return 1 }
        return step > 0 ? zooms.first { $0 > now + 0.001 } : zooms.last { $0 < now - 0.001 }
    }
    func canZoom(_ chat: UUID, _ step: Int) -> Bool {
        guard let view = frontTab(chat)?.webView, view.url != nil else { return false }
        return Self.zoom(view.pageZoom, step) != nil
    }
    func zoom(_ chat: UUID, _ step: Int) {
        guard let view = frontTab(chat)?.webView, let zoom = Self.zoom(view.pageZoom, step) else { return }
        view.pageZoom = zoom
        // What the agent's marks are drawn on has moved.
        revision += 1
    }

    /// Opens the find bar over the page, or puts the keyboard back in it.
    func openFind(_ chat: UUID) {
        guard frontTab(chat)?.webView.url != nil else { return }
        finds[chat, default: BrowserFind()].asked += 1
    }
    /// Closes it. The keyboard goes back to the page, where the words found are still chosen.
    func closeFind(_ chat: UUID) {
        guard finds.removeValue(forKey: chat) != nil else { return }
        // WebKit marks the match in yellow, over whatever the page does next, until it is told to take the mark away.
        let selector = NSSelectorFromString("_hideFindUI")
        if let view = frontTab(chat)?.webView, view.responds(to: selector) { view.perform(selector) }
        if findKeys == chat { pageFocus[chat, default: 0] += 1 }
        findKeys = nil
    }
    /// Looks for the bar's words: the next ones, or the ones before. `typed`: they changed, so the match that is chosen
    /// may still be the one.
    func find(_ chat: UUID, back: Bool = false, typed: Bool = false) async {
        guard let query = finds[chat]?.query, let view = frontTab(chat)?.webView else { return }
        guard !query.isEmpty else {
            finds[chat]?.missing = false
            return
        }
        if typed { _ = try? await view.callAsyncJavaScript("getSelection()?.rangeCount && getSelection().collapseToStart()", contentWorld: .defaultClient) }
        let way = WKFindConfiguration()
        way.backwards = back
        way.caseSensitive = false
        way.wraps = true
        let found = try? await view.find(query, configuration: way).matchFound
        guard finds[chat]?.query == query else { return }
        finds[chat]?.missing = found != true
    }
}

extension PickerState {
    /// The chat whose browser has the keyboard, of the window's commands.
    var browserKeys: UUID? {
        guard let chat = terminals.shown?.id, browserShown else { return nil }
        return browsers.findKeys == chat || BrowserPane.keepsKeys(NSApp?.keyWindow?.firstResponder) ? chat : nil
    }
    private static func step(_ command: Command) -> Int? {
        switch command {
        case .biggerText: 1
        case .smallerText: -1
        case .defaultText: 0
        default: nil
        }
    }
    /// The browser's answer to a command that is the page's while the keyboard is there. Nil: it is the window's.
    func browserTitle(_ command: Command) -> String? {
        guard [.reload, .biggerText, .smallerText, .defaultText].contains(command), browserKeys != nil else { return nil }
        return switch command {
        case .reload: "Reload Page"
        case .biggerText: "Zoom In"
        case .smallerText: "Zoom Out"
        default: "Actual Size"
        }
    }
    func browserCan(_ command: Command) -> Bool? {
        guard let step = Self.step(command), let chat = browserKeys else { return nil }
        return browsers.canZoom(chat, step)
    }
    /// True when the page took it.
    func browserPerforms(_ command: Command) -> Bool {
        guard [.find, .reload].contains(command) || Self.step(command) != nil, let chat = browserKeys else { return false }
        switch command {
        case .find: browsers.openFind(chat)
        case .reload: if let front = browsers.groups[chat]?.front { browsers.reload(chat, front) }
        default: if let step = Self.step(command) { browsers.zoom(chat, step) }
        }
        return true
    }
}

/// The find bar, over the page's top as the conversation's is over its column (`ChatFindBar`).
struct BrowserFindBar: View {
    let hub: BrowserHub
    let chat: UUID
    @FocusState private var focused: Bool

    var body: some View {
        if let find = hub.finds[chat] {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Find on Page", text: Binding(get: { hub.finds[chat]?.query ?? "" }, set: { hub.finds[chat]?.query = $0 }))
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { step(back: false) }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        step(back: true)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        hub.closeFind(chat)
                        return .handled
                    }
                if find.missing { Text("No matches").font(.callout).foregroundStyle(.secondary).fixedSize() }
                ControlGroup {
                    Button("Previous Match", systemImage: "chevron.up") { step(back: true) }.keyboardShortcut("g", modifiers: [.command, .shift])
                    Button("Next Match", systemImage: "chevron.down") { step(back: false) }.keyboardShortcut("g", modifiers: .command)
                }
                .labelStyle(.iconOnly).controlSize(.small).fixedSize().disabled(find.query.isEmpty || find.missing)
                Button("Done") { hub.closeFind(chat) }.controlSize(.small)
            }
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6)
            .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .frame(maxWidth: 380).padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .task(id: find.query) { await hub.find(chat, typed: true) }
            // As in the conversation's bar: a field that has just come in may not take the keyboard at once.
            .task(id: find.asked) {
                for wait in [0, 50, 100, 200] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    focused = true
                }
            }
            .onChange(of: focused) { hub.findKeys = focused ? chat : hub.findKeys == chat ? nil : hub.findKeys }
            .onDisappear { if hub.findKeys == chat { hub.findKeys = nil } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Find on Page")
        }
    }
    private func step(back: Bool) { Task { await hub.find(chat, back: back) } }
}
