import SwiftUI
import AppKit

struct Feedback: View {
    @ObservedObject var state: PickerState
    var body: some View {
        if !state.notice.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                Text(state.notice).lineLimit(2)
                if state.notice.contains("undo") {
                    Button("Undo") { state.undo() }.buttonStyle(.link)
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

struct ProjectDetail: View {
    @ObservedObject var state: PickerState
    private var ready: Bool { state.catalog.state == .ready }
    private var available: Bool { !state.path.isEmpty && folder(state.path) }

    var body: some View {
        if let project = state.selected {
            Form {
                Section {
                    modelChoice
                    LabeledContent {
                        if let model = state.chosen {
                            Text(model.note.isEmpty ? model.context : "\(model.note.capitalized) · \(model.context)")
                                .monospacedDigit()
                        } else {
                            Text("Automatic")
                        }
                    } label: {
                        Label("Context window", systemImage: "rectangle.expand.vertical")
                    }
                    .help(state.chosen?.limit.map { "\($0.formatted()) tokens · Managed by oMLX" } ?? "Managed by oMLX")
                    LabeledContent {
                        if let model = state.chosen {
                            HStack(spacing: 5) {
                                Image(systemName: "circle.fill").font(.caption2)
                                    .foregroundStyle(model.blocked ? .orange : model.loaded ? .green : Color.secondary)
                                Text(model.blocked ? "Unavailable" : model.availability)
                            }
                        } else {
                            Text(!ready ? "Waiting for oMLX" : state.modelID.isEmpty ? "No model selected" : "Unavailable")
                        }
                    } label: {
                        Label("Model status", systemImage: "memorychip")
                    }
                } header: {
                    projectIdentity(project)
                } footer: {
                    if state.screen == .projects && state.tool != "claude" { Feedback(state: state) }
                }
                if state.tool == "claude" { recentChats }
            }
            .formStyle(.grouped)
            // In a short window the chats scroll under the buttons, so the bar fades them out.
            .safeAreaBar(edge: .bottom) {
                commands.padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 8)
            }
        } else {
            ContentUnavailableView {
                if state.filter.isEmpty {
                    Label("Open a project", systemImage: "folder.badge.plus")
                } else {
                    Label("No matching projects", systemImage: "magnifyingglass")
                }
            } description: {
                Text(state.filter.isEmpty ? "Choose a folder or drop it here to get started." : "Try another name or folder path.")
            } actions: {
                if state.filter.isEmpty {
                    Button("Open Folder…") { state.chooseFolder() }.buttonStyle(.borderedProminent)
                } else {
                    Button("Clear Search") { state.search = ""; state.searching = false }
                }
                Feedback(state: state)
            }
        }
    }

    private static let defaultFolder = NSImage(contentsOfFile:
        "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns")

    private func projectIdentity(_ project: Project) -> some View {
        let url = URL(fileURLWithPath: project.path)
        return VStack(spacing: 5) {
            if available {
                Button { NSWorkspace.shared.open(url) } label: {
                    Image(nsImage: Self.defaultFolder ?? NSWorkspace.shared.icon(forFile: project.path))
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: 92, height: 92)
                }.buttonStyle(.plain)
                    .help("Open in Finder (O)").accessibilityLabel("Open in Finder")
            } else {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.largeTitle).foregroundStyle(.orange).frame(height: 78)
            }
            Text(project.name)
                .font(.title.bold()).foregroundStyle(.primary)
                .lineLimit(1).truncationMode(.middle).help(project.name)
            Button { NSWorkspace.shared.open(url) } label: {
                HStack(spacing: 4) {
                    Text(shortened(project.path)).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.up.right").font(.caption2)
                }.font(.body).foregroundStyle(.secondary)
            }.disabled(!available).buttonStyle(.plain).help(project.path)
            if !available { Text("Folder unavailable").font(.callout).foregroundStyle(.orange) }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6).padding(.bottom, 20)
        .textCase(nil)
    }

    private var modelChoice: some View {
        Picker(selection: Binding(get: { state.chosen?.id ?? "" }, set: state.pickModel)) {
            if state.chosen == nil {
                Text(state.modelID.isEmpty ? "Choose Model…" : state.modelID).tag("").disabled(true)
                Divider()
            }
            ForEach(state.catalog.models) { model in
                Text(model.id).tag(model.id).disabled(model.blocked)
            }
            Divider()
            Button("Browse Models…") { state.show(.models) }
        } label: {
            Label("Model", systemImage: "cpu")
        }
        .pickerStyle(.menu)
        .lineLimit(1).truncationMode(.middle)
        .help(state.modelID.isEmpty ? "Choose a model (M)" : "\(state.modelID) · Browse models (M)")
    }

    // The newest chats stay in view so an earlier conversation is one click away.
    private var recentChats: some View {
        Section {
            if state.chats.isEmpty {
                Text("No earlier chats in this folder").foregroundStyle(.secondary)
            }
            ForEach(state.chats.prefix(3)) { chat in
                Button { state.resume(chat) } label: {
                    ChatRow(chat: chat, oversized: state.oversized(chat), compact: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!ready || !available)
                .help("Resume “\(chat.title)”")
            }
        } header: {
            HStack {
                Text("Recent Chats")
                Spacer()
                if state.chats.count > 3 {
                    Button("Show All") { state.show(.chats) }
                        .buttonStyle(.link).font(.callout).help("Browse all chats (R)")
                }
            }
        } footer: {
            if state.screen == .projects { Feedback(state: state) }
        }
    }

    private var commands: some View {
        HStack {
            if state.tool == "claude" {
                Button("Resume…") { state.show(.chats) }.help("Choose an earlier chat (R)")
                Button("Continue") { state.launch("continue") }
                    .help(state.chats.first.map { "Continue “\($0.title)” (C)" } ?? "Continue last chat (C)")
            }
            Spacer()
            Button(state.tool == "claude" ? "New Chat" : "Launch \(state.tool)") { state.launch("new") }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .help("Start a new chat (Return)")
        }
        .controlSize(.large).disabled(!ready || !available)
    }
}

struct SettingsView: View {
    @ObservedObject var state: PickerState

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Open in", selection: Binding(get: { state.terminal }, set: state.setMode)) {
                        Text("Quick Window").tag(false)
                        Text("Terminal").tag(true)
                    }
                    Picker("Appearance", selection: Binding(get: { state.appearance }, set: state.setAppearance)) {
                        ForEach(Appearance.allCases, id: \.self) { item in
                            Text(item.name).tag(item)
                        }
                    }
                } header: {
                    Text("Settings").font(.title2.bold())
                } footer: {
                    Text("Both views share recent projects, pins and model choices. Press comma in the Terminal menu to switch back.")
                }
                Section("Context window") {
                    Text("oMLX manages context automatically. Claude Code uses the smallest limit across the selected models. An estimate can change after loading.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Feedback(state: state)
            }
            .formStyle(.grouped)
            HStack {
                Text("Claude × oMLX \(version)").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { state.show(.projects) }.keyboardShortcut(.defaultAction)
            }.padding([.horizontal, .bottom], 20)
        }
        .frame(width: 468, height: 360)
    }
}
