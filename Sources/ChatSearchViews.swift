import SwiftUI

// Search Inside Chats as it is seen: the rows under the sidebar's own results, the question before the index is made, the
// list behind Show All, and the row in Settings › Chats. What they show and do is `ChatSearch`. Everything that was said
// is drawn as plain text: words from a web page or a model are never a link or Markdown here.

/// The rows that Search Inside Chats adds under the projects a search found, inside the sidebar's list. A row's tag is
/// `ChatHit.tag`, so that the list selects it as any other row. A click opens it.
struct ChatSearchRows: View {
    let search: ChatSearch
    /// A folder's project, as its row in the sidebar is called, and whether the folder is there.
    var project: (String) -> String = { ($0 as NSString).lastPathComponent }
    var available: (String) -> Bool = { _ in true }
    /// The row that is chosen has the accent colour, as the list's other rows then (`SidebarKeys`).
    var lit = false
    let open: (ChatHit) -> Void
    let showAll: () -> Void

    var body: some View {
        switch search.below {
        case .nothing: EmptyView()
        case .offer: ChatSearchOffer(search: search).selectionDisabled()
        case .chats:
            Section("Inside Chats") {
                ForEach(search.hits) { hit in
                    let chosen = hit.id == search.chosen
                    ChatHitRow(hit: hit, project: project(hit.folder), available: available(hit.folder)).tag(hit.tag)
                        // The sidebar's list draws no selection of its own.
                        .environment(\.sidebarLit, lit && chosen)
                        .listRowBackground(SidebarGround(chosen: chosen, lit: lit))
                        // Beside the list's own click, which selects the row: one that is selected already tells the list nothing.
                        .simultaneousGesture(TapGesture().onEnded { open(hit) })
                }
                if let answer = search.answer, answer.chats > answer.hits.count || answer.capped {
                    // Of a word that was said very often it is not known in how many chats until all are gone through.
                    Button(answer.capped ? "Show All" : "Show All \(answer.chats.grouped)", action: showAll)
                        .buttonStyle(.link).font(.callout).selectionDisabled()
                }
                ChatSearchState(search: search).selectionDisabled()
            }
        }
    }
}

extension ChatHit {
    /// The row's name in the sidebar's list, where a project's is its path and an open chat's is its own.
    var tag: String { ChatHit.tag(id) }
    static func tag(_ id: ID) -> String { "said:" + id }
}

/// How the index stands, under the rows: nothing found, being made, damaged, or no room on the disk.
struct ChatSearchState: View {
    let search: ChatSearch

    private var damaged: some View {
        Label { Text("The index could not be read.").foregroundStyle(.secondary) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            .labelStyle(ChatSearchSign())
    }
    private var again: some View { Button("Make It Again") { search.remake() }.controlSize(.small).fixedSize() }

    var body: some View {
        if search.standing.trouble == .damaged {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { damaged.lineLimit(1); Spacer(minLength: 4); again }
                VStack(alignment: .leading, spacing: 6) { damaged.lineLimit(nil).fixedSize(horizontal: false, vertical: true); again }
            }
            .font(.callout)
        } else {
            // "Not said" is only true once everything was read.
            if let answer = search.answer, answer.typed == search.typed, answer.hits.isEmpty, search.standing.made {
                Text("Not said in any chat.").font(.callout).foregroundStyle(.secondary)
            }
            if search.standing.trouble == .lowDisk {
                Text("Paused: this Mac is low on disk space.").font(.callout).foregroundStyle(.secondary).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            } else if let making = search.making {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: making).progressViewStyle(.linear).controlSize(.small).labelsHidden()
                    // It waits while a chat works, maybe before it knows how many there are.
                    Text(search.standing.of > 0 ? "Reading your chats: \(search.standing.done.grouped) of \(search.standing.of.grouped)" : "Reading your chats")
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.top, 4)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// One chat in which the words were said: its title, the line with the words in bold, and the project, the harness and
/// the day.
struct ChatHitRow: View {
    let hit: ChatHit
    let project: String
    var available = true
    /// Says when the chat's beginning is not in the index. The sidebar has no room for it and says it in the tooltip.
    var whole = false
    var now = Date()
    @Environment(\.sidebarLit) private var lit

    static let cut = "The beginning of this chat is too long ago to search."

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: hit.name).foregroundStyle(lit ? .white : .primary).lineLimit(1).truncationMode(.tail)
            line.font(.subheadline).foregroundStyle(lit ? .white : .secondary).lineLimit(2)
            Text(verbatim: detail).font(.subheadline).foregroundStyle(lit ? .white : .secondary).lineLimit(1)
            if whole, hit.cut { Text(Self.cut).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(hit.cut && !whole ? hit.name + "\n" + Self.cut : hit.name)
        .accessibilityElement(children: .combine)
    }

    private var line: Text {
        let snippet = hit.snippet, match = Text(verbatim: snippet.match).fontWeight(.bold).foregroundStyle(lit ? .white : .primary)
        return Text("\(Text(verbatim: (hit.who == .person ? "You: " : "") + snippet.before))\(match)\(Text(verbatim: snippet.after))")
    }
    var detail: String {
        [project, available ? Harness.named(hit.harness).short : "The folder is gone", available ? ChatHitRow.day(hit.time, now: now) : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
    /// "today", "yesterday", "Dec 12", and the year with one that is over.
    static func day(_ time: Date, now: Date, calendar: Calendar = .current) -> String {
        if time > now || calendar.isDate(time, inSameDayAs: now) { return "today" }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(time, inSameDayAs: before) { return "yesterday" }
        let same = calendar.isDate(time, equalTo: now, toGranularity: .year)
        var style = Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
        if !same { style = style.year() }
        return time.formatted(style)
    }
}

/// A sign close to its words: a label in the sidebar's list would leave a project's folder room for it.
private struct ChatSearchSign: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) { configuration.icon.accessibilityHidden(true); configuration.title }
    }
}

/// The row while it is off: what it could do, with the question behind its button, and ✕, which puts it away for good.
/// In a sidebar as narrow as it mostly is, the button is under the words: none of them is cut off.
struct ChatSearchOffer: View {
    let search: ChatSearch
    @State private var asking = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { words.lineLimit(1); Spacer(minLength: 4); on; away }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { words.lineLimit(nil).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 4); away }
                on
            }
        }
        .font(.callout)
        .modifier(ChatSearchQuestion(search: search, asking: $asking))
    }
    private var words: some View { Text("Search inside chats too").foregroundStyle(.secondary) }
    private var on: some View { Button("Turn On…") { asking = true }.controlSize(.small).fixedSize() }
    private var away: some View {
        Button("Don't Offer Again", systemImage: "xmark") { search.dismiss() }
            .labelStyle(.iconOnly).buttonStyle(.borderless).font(.caption).foregroundStyle(.secondary)
            .help("Don't offer again. Settings › Chats has it.")
    }
}

/// "Search inside your chats?", before the index is made.
struct ChatSearchQuestion: ViewModifier {
    let search: ChatSearch
    @Binding var asking: Bool

    static let title = "Search inside your chats?"
    static let message = "\(appName) makes an index of what you and the models wrote. It is a second copy of those words, on this Mac only, "
        + "which only your account can read. Tools' output and thinking are left out.\n\nYou can delete it with one button in Settings › Chats."

    func body(content: Content) -> some View {
        content.alert(Self.title, isPresented: $asking) {
            Button("Make the Index") { search.turnOn() }.keyboardShortcut(.defaultAction)
            Button("Not Now", role: .cancel) {}
        } message: {
            Text(verbatim: Self.message)
        }
    }
}

/// The row in Settings › Chats: how much the index holds, Delete Index…, and the switch. On asks what the sidebar's row
/// asks; off deletes the index, and asks what the button asks: an index that nobody uses does not lie about.
struct ChatSearchSetting: View {
    let search: ChatSearch
    let text: SettingText
    /// Said at the foot of the window when the index could not be deleted.
    var say: (String) -> Void = { _ in }
    @State private var asking = false
    @State private var removing = false

    static let failed = "Could not delete the search index."
    static let title = "Delete the search index?"
    static let message = "The chats stay where the harnesses keep them. Search Inside Chats is switched off."

    var body: some View {
        SettingLine(text: words, enabled: search.available) {
            HStack(spacing: 12) {
                if search.on { Button("Delete Index…") { removing = true }.disabled(search.deleting) }
                Toggle(text.title, isOn: Binding(get: { search.on }, set: { if $0 { asking = true } else { removing = true } }))
                    .labelsHidden().disabled(search.deleting)
            }
        }
        .modifier(ChatSearchQuestion(search: search, asking: $asking))
        .alert(Self.title, isPresented: $removing) {
            Button("Delete", role: .destructive) {
                Task {
                    await search.turnOff()
                    if search.stuck { say(Self.failed) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: Self.message)
        }
    }

    /// The catalog's line, and once there is an index how much it holds.
    private var words: SettingText {
        guard search.on, let counts = Self.counts(search.standing) else { return text }
        return SettingText(id: text.id, pane: text.pane, section: text.section, title: text.title, detail: text.detail + " " + counts,
                           help: text.help, keywords: text.keywords)
    }
    /// "1,930 chats, 107 MB."
    static func counts(_ standing: ChatIndex.Standing) -> String? {
        guard standing.chats > 0 else { return nil }
        let size = Double(standing.bytes) / 1_000_000
        return "\(standing.chats == 1 ? "1 chat" : standing.chats.grouped + " chats"), \(size < 1 ? "less than 1 MB" : Int(size.rounded()).grouped + " MB")."
    }
}

/// Show All: every chat the words were said in, in the window's list of chats.
struct ChatSearchAll: View {
    let search: ChatSearch
    var project: (String) -> String = { ($0 as NSString).lastPathComponent }
    var available: (String) -> Bool = { _ in true }
    let open: (ChatHit) -> Void
    let close: () -> Void

    var body: some View {
        let hits = search.all?.hits ?? []
        VStack(spacing: 0) {
            HStack {
                Text("Inside Chats").font(.title2.bold())
                Spacer()
                Text(verbatim: "“\(search.typed)”").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            .padding(18)
            Divider()
            ScrollViewReader { proxy in
                List(hits, selection: Binding(get: { search.chosen }, set: { if let id = $0 { search.chosen = id } })) { hit in
                    ChatHitRow(hit: hit, project: project(hit.folder), available: available(hit.folder), whole: true).tag(hit.id)
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                    if let hit = hits.first(where: { ids.contains($0.id) }) { open(hit) }
                }
                .task(id: search.chosen) {
                    // AppKit must finish updating the list before a scroll request.
                    await Task.yield()
                    guard !Task.isCancelled, let chosen = search.chosen else { return }
                    proxy.scrollTo(chosen)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Open") { if let hit = search.hit { open(hit) } }.keyboardShortcut(.defaultAction).disabled(search.hit == nil)
            }
            .padding(16)
        }
        .frame(width: 560, height: 420)
    }
}

private extension Int {
    /// "1,930", as the app's other figures read whatever the Mac's region.
    var grouped: String { formatted(.number.locale(Locale(identifier: "en_US"))) }
}
