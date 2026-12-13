import SwiftUI
import AppKit

struct PickerView: View {
    @ObservedObject var state: PickerState
    @LocalState private var columns: NavigationSplitViewVisibility = .all

    private var selection: Binding<String?> {
        Binding(get: { state.selected?.path }, set: { path in
            guard let item = state.matches.first(where: { $0.path == path }) else { return }
            state.select(item)
        })
    }

    private func presented(_ screen: Screen) -> Binding<Bool> {
        Binding(get: { state.screen == screen }, set: { shown in
            if !shown && state.screen == screen { state.show(.projects) }
        })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 242, max: 310)
        } detail: {
            ProjectDetail(state: state)
                .navigationTitle("Claude × oMLX")
                .toolbar {
                    ToolbarItem(placement: .status) { serverStatus }
                        .sharedBackgroundVisibility(.hidden)
                    ToolbarItemGroup(placement: .primaryAction) {
                        if !waiting && state.catalog.state == .offline {
                            Button("Start oMLX", systemImage: "play.fill") { state.startServer() }
                                .help("Start oMLX")
                        } else if !waiting && state.catalog.state != .ready {
                            Button("Refresh", systemImage: "arrow.clockwise") { Task { await state.refresh() } }
                                .help("Refresh (⌘R)")
                        }
                        Button("Open Terminal Menu", systemImage: "terminal") { state.openTerminal() }
                            .help("Open Terminal Menu")
                        Button("Settings…", systemImage: "gearshape") { state.show(.preferences) }
                            .help("Settings (⌘,)")
                    }
                }
        }
        .modifier(NativeSearch(text: $state.search, focused: $state.searching,
                               placement: .sidebar, prompt: "Search Projects"))
        .onChange(of: state.searching) { _, searching in
            if searching { columns = .all }
        }
        .sheet(isPresented: presented(.models)) { ModelBrowser(state: state) }
        .sheet(isPresented: presented(.chats)) { ChatBrowser(state: state) }
        .sheet(isPresented: presented(.preferences)) { SettingsView(state: state) }
        .onDrop(of: ["public.file-url"], isTargeted: nil) { providers in
            guard let item = providers.first else { return false }
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in state.choose(folder(url.path) ? url.path : url.deletingLastPathComponent().path) }
            }
            return true
        }
    }

    private var sidebar: some View {
        ScrollViewReader { proxy in
            let projects = state.matches
            let sections = [(title: "Pinned", items: projects.filter(\.pinned)),
                            (title: "Recent", items: projects.filter { !$0.pinned })]
                .filter { !$0.items.isEmpty }
            List(selection: selection) {
                ForEach(sections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.items) { project in
                            ProjectRow(project: project) { state.edit(project, remove: false) }
                                .tag(project.id)
                        }
                    }
                }
                if projects.isEmpty {
                    Text(state.filter.isEmpty ? "No recent folders" : "No results")
                        .foregroundStyle(.secondary).selectionDisabled()
                }
            }
            .listStyle(.sidebar)
            // AppKit can reenter the outline delegate when a section reappears
            // above the selection. Only rebuild when the set of sections changes.
            .id(sections.map(\.title))
            .contextMenu(forSelectionType: String.self) { ids in
                if let item = state.projects.first(where: { ids.contains($0.id) }) {
                    Button("Choose Model…", systemImage: "cpu") {
                        state.select(item)
                        state.show(.models)
                    }
                    Button("Open in Finder", systemImage: "folder") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                    }.disabled(!folder(item.path))
                    Button(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin") {
                        state.edit(item, remove: false)
                    }
                    Divider()
                    Button("Remove from History", systemImage: "minus.circle") { state.edit(item, remove: true) }
                } else {
                    Button("Open Folder…", systemImage: "folder.badge.plus") { state.chooseFolder() }
                }
            } primaryAction: { ids in
                if let item = state.matches.first(where: { ids.contains($0.id) }) {
                    state.select(item)
                    state.launch("new")
                }
            }
            .task(id: state.path) {
                // AppKit must finish updating the list before a scroll request.
                await Task.yield()
                guard !Task.isCancelled, !state.path.isEmpty else { return }
                proxy.scrollTo(state.path)
            }
            .safeAreaInset(edge: .bottom, alignment: .leading) {
                Button("Open Folder…", systemImage: "folder.badge.plus") { state.chooseFolder() }
                    .buttonStyle(.borderless)
                    .help("Open Folder (⌘O)")
                    .padding(.horizontal, 17).padding(.vertical, 14)
            }
        }
    }

    private var waiting: Bool {
        state.starting || [.checking, .loading].contains(state.catalog.state)
    }

    private var serverStatus: some View {
        let status = state.starting ? "Starting…" : state.catalog.state == .offline ? "Offline" : state.catalog.message
        return HStack(spacing: 5) {
            if waiting {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "circle.fill")
                    .font(.caption2).imageScale(.small)
                    .foregroundStyle(state.catalog.state == .ready ? .green : .orange)
            }
            Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("oMLX status")
        .accessibilityValue(status)
        .help(state.catalog.message)
    }
}

private struct ProjectRow: View {
    let project: Project
    let togglePin: () -> Void
    @LocalState private var hovering = false

    var body: some View {
        HStack {
            Label(project.name, systemImage: folder(project.path) ? "folder" : "externaldrive.badge.exclamationmark")
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if hovering || project.pinned {
                Button(project.pinned ? "Unpin" : "Pin", systemImage: project.pinned ? "pin.fill" : "pin",
                       action: togglePin)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help(project.pinned ? "Unpin (F)" : "Pin (F)")
            } else if project.time > 0 {
                let date = Date(timeIntervalSince1970: Double(project.time))
                Text(date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .onHover { hovering = $0 }
        .help(shortened(project.path))
    }
}

// Use the system search field and its standard focus, cancel and clear actions.
struct NativeSearch: ViewModifier {
    @Binding var text: String
    @Binding var focused: Bool
    var placement: SearchFieldPlacement
    var prompt: LocalizedStringKey
    @FocusState private var field: Bool

    func body(content: Content) -> some View {
        content.searchable(text: $text, placement: placement, prompt: prompt)
            .searchFocused($field)
            .onChange(of: focused) { _, value in field = value }
            .onChange(of: field) { _, value in focused = value }
    }
}
