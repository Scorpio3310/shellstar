import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Feedback: View {
    let state: PickerState
    var body: some View {
        if !state.notice.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "info.circle").accessibilityHidden(true)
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

/// One tier model that is too small blocks every model. Say so wherever a model is chosen.
struct TierIssue: View {
    let text: String
    var body: some View {
        if !text.isEmpty {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ProjectDetail: View {
    let state: PickerState
    private var ready: Bool { state.catalog.state == .ready }
    private var available: Bool { !state.path.isEmpty && state.available(state.path) }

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
                        Label("Context Window", systemImage: "rectangle.expand.vertical")
                    }
                    .help(state.chosen?.limit.map { "\($0.formatted()) tokens · Managed by oMLX" } ?? "Managed by oMLX")
                    LabeledContent {
                        if let model = state.chosen {
                            HStack(spacing: 5) {
                                Image(systemName: "circle.fill").font(.caption2).accessibilityHidden(true)
                                    .foregroundStyle(model.blocked ? .orange : model.loaded ? .green : Color.secondary)
                                Text(model.blocked ? "Unavailable" : model.availability)
                            }
                            .help(model.blocked ? model.reason : model.availability)
                        } else {
                            Text(!ready ? "Waiting for oMLX" : state.modelID.isEmpty ? "No model selected" : "Unavailable")
                        }
                    } label: {
                        Label("Model Status", systemImage: "memorychip")
                    }
                    TierIssue(text: state.catalog.issue)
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
                    Label("Open a Project", systemImage: "folder.badge.plus")
                } else {
                    Label("No Matching Projects", systemImage: "magnifyingglass")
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
        VStack(spacing: 5) {
            if available {
                Button { state.reveal(project) } label: {
                    Image(nsImage: Self.defaultFolder ?? NSWorkspace.shared.icon(for: .folder))
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: 92, height: 92)
                }.buttonStyle(.plain)
                    .help("Show in Finder (O)").accessibilityLabel("Show in Finder")
            } else {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.largeTitle).foregroundStyle(.orange).frame(height: 78).accessibilityHidden(true)
            }
            Text(project.name)
                .font(.title.bold()).foregroundStyle(.primary)
                .lineLimit(1).truncationMode(.middle).help(project.name)
            Button { state.reveal(project) } label: {
                HStack(spacing: 4) {
                    Text(shortened(project.path)).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.up.right").font(.caption2).accessibilityHidden(true)
                }.font(.body).foregroundStyle(.secondary)
            }.disabled(!available).buttonStyle(.plain).help(project.path)
                .accessibilityHint("Shows the folder in Finder")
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
            Button(state.title(.newChat)) { state.launch("new") }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .help("Start a new chat (Return)")
        }
        .controlSize(.large).disabled(!ready || !available)
    }
}

/// The content of the Settings window. Changes apply as they are made, so there is nothing to confirm.
struct SettingsView: View {
    let state: PickerState

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Open In", selection: Binding(get: { state.terminal }, set: state.setMode)) {
                        Text("Quick Window").tag(false)
                        Text("Terminal").tag(true)
                    }
                    Picker("Appearance", selection: Binding(get: { state.appearance }, set: state.setAppearance)) {
                        ForEach(Appearance.allCases, id: \.self) { item in
                            Text(item.name).tag(item)
                        }
                    }
                } footer: {
                    Text("Both views share recent projects, pins and model choices. Press comma in the Terminal menu to switch back.")
                }
                Section("Context Window") {
                    Text("oMLX manages context automatically. Claude Code uses the smallest limit across the selected models. An estimate can change after loading.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            Text(state.settingsNotice.isEmpty ? "Claude × oMLX \(version)" : state.settingsNotice)
                .font(.callout).foregroundStyle(.secondary).lineLimit(1).padding(.bottom, 18)
        }
        .frame(width: LauncherLayout.settings.width, height: LauncherLayout.settings.height)
    }
}
