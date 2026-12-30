import SwiftUI

/// What belongs to Your Own under the tiles: which theme it is, its four colours, and what more its file has. A theme from somebody else can be dropped here.
struct ThemeSettings: View {
    let state: PickerState
    @Binding var look: ColorScheme
    /// The question that is up, and the name that is being written in it.
    @State private var renames = false
    @State private var deletes = false
    @State private var name = ""
    @State private var over = false

    var body: some View {
        let themes = state.themes, theme = state.ownTheme
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Theme").accessibilityHidden(true)
                menu(themes)
            }
            .padding(.bottom, 8)
            // What they change is a file, which may be one that can't be read now.
            ReadingInkRows(inks: state.readingInks, page: theme.page, locked: themes.mistake != nil, look: $look) { part, dark, ink in
                var next = state.readingInks
                next[part][dark: dark] = ink
                state.setReadingInks(next)
            }
            Divider().padding(.top, 9)
            HStack(alignment: .center, spacing: 8) {
                Text("Letters, sizes, spacing and all other colours are in the theme’s file. What you save there shows at once.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Edit as JSON…") { InkPanel.shared.leave(); state.editTheme() }
                    .fixedSize().help("Opens the theme’s file in your editor. The first time it is written with everything that can be changed.")
                Button("Reset") { InkPanel.shared.leave(); state.resetTheme() }
                    .fixedSize().disabled(!state.themeChanged)
                    .help(themes.file == nil ? "Goes back to the colours of the style Colour, for light and dark" : "Everything is as in the style Colour again. The theme as it was is kept in the folder “\(ThemeFolder.aside)”.")
            }
            .controlSize(.small).padding(.top, 9)
            ThemeNotes(themes: themes)
        }
        .padding(over ? 6 : 0)
        .overlay { if over { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) } }
        .padding(over ? -6 : 0)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in state.dropTheme(urls) } isTargeted: { over = $0 }
        .alert("Rename Theme", isPresented: $renames) {
            TextField("Name", text: $name)
            Button("Rename") { state.renameTheme(name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete “\(themes.name)”?", isPresented: $deletes) {
            Button("Delete", role: .destructive) { state.deleteTheme() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Its file goes to the Trash.") }
    }

    private func menu(_ themes: ThemeKeeper) -> some View {
        Menu {
            Picker("Theme", selection: Binding(get: { themes.file }, set: { if let file = $0 { InkPanel.shared.leave(); state.chooseTheme(file) } })) {
                // The four colours alone, until they have a file.
                if themes.file == nil { Text(verbatim: themes.name).tag(String?.none) }
                ForEach(themes.all) { Text(verbatim: $0.name).tag(String?.some($0.file)) }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("New Theme") { InkPanel.shared.leave(); state.newTheme() }
            Button("Rename…") { name = themes.name; renames = true }
            Button("Delete…") { deletes = true }.disabled(themes.file == nil)
            Divider()
            Button("Import…") { InkPanel.shared.leave(); state.importTheme() }
            Button("Show in Finder") { state.revealTheme() }
        } label: { Text(verbatim: themes.name).lineLimit(1).truncationMode(.middle) }
        .menuStyle(.button).controlSize(.small).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 260, alignment: .leading)
        .help("Your themes, and where one is made, imported or found in Finder")
        .accessibilityLabel("Theme").accessibilityValue(themes.name)
    }
}

/// What in the theme's file isn't right, by its lines: three of them, and how many more there are.
struct ThemeNotes: View {
    let themes: ThemeKeeper
    static let most = 3

    /// The words, the first ones as they show.
    static func words(_ themes: ThemeKeeper) -> (shown: [String], more: [String]) {
        if let mistake = themes.mistake { return ([mistake + (themes.stays ? " Until that is mended, everything looks as before." : " Until that is mended, the four colours alone are used.")], []) }
        let all = themes.read?.notes.map(\.text) ?? []
        return (Array(all.prefix(most)), Array(all.dropFirst(most)))
    }

    var body: some View {
        let (shown, more) = Self.words(themes)
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, words in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                        Text(verbatim: words).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !more.isEmpty {
                    Text("and \(more.count) more").padding(.leading, 19).help(more.joined(separator: "\n")).accessibilityLabel("and \(more.count) more: " + more.joined(separator: " "))
                }
            }
            .font(.system(size: 11.5)).foregroundStyle(ChatInk.warning).padding(.top, 9)
            .accessibilityElement(children: .contain)
        }
    }
}
