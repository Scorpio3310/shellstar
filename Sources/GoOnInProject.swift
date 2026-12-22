import SwiftUI

// The views of the chats without a project: the sheet Go On in a Project with its button and the line it leaves behind,
// the head of the folder's own page, Just Chat on the welcome screen, and the banner for a folder that can't be made.

/// What the sheet Go On in a Project holds while it is up: the project chosen, and which files go along.
@MainActor @Observable final class GoOnEditor: Identifiable {
    /// The chat that goes on.
    let chat: OpenChat.ID
    let title: String
    let files: [GoOnFile]
    private(set) var projects: [Project]
    /// The chosen project's folder. Empty while none is.
    private(set) var project: String
    /// Why files stay out of the chosen project, by their names.
    private(set) var left: [String: LooseCopy.Left] = [:]
    /// The chosen project has been looked at.
    private(set) var looked = false
    /// The files the person took the tick from.
    var unticked: Set<String> = []
    /// The chat is on its way.
    var going = false
    /// What kept it from going on.
    var problem: String?
    @ObservationIgnored private let from: String
    @ObservationIgnored private var looking: Task<Void, Never>?

    init(chat: OpenChat.ID, title: String, from: String, files: [GoOnFile], projects: [Project]) {
        self.chat = chat
        self.title = title
        self.from = from
        self.files = files
        self.projects = projects
        project = projects.first?.path ?? ""
        look()
    }

    /// The project's name, for the words about it.
    var name: String { Project(path: project).name }
    /// The files that would be copied.
    var ticked: [GoOnFile] { files.filter { left[$0.name] == nil && !unticked.contains($0.name) } }
    var ready: Bool { !project.isEmpty && looked && !going }

    /// Another project: one of the list, or a folder that joins it.
    func pick(_ path: String) {
        guard !going, !path.isEmpty, path != project else { return }
        problem = nil
        if LooseChats.is(path) { problem = "This is the folder the chat is in. Choose another."; return }
        if !projects.contains(where: { $0.path == path }) { projects.insert(Project(path: path), at: 0) }
        project = path
        look()
    }
    /// Looks at which files the project has already. What an earlier look says of another project no longer counts.
    func look() {
        looking?.cancel()
        guard !project.isEmpty else { looked = false; return }
        looked = false
        let names = files.map(\.name), from = from, project = project
        looking = Task { [weak self] in
            let left = await Task.detached { LooseCopy.look(names, from: from, to: project) }.value
            guard let self, !Task.isCancelled, self.project == project else { return }
            self.left = left
            self.looked = true
        }
    }
    /// For the checks: the look that was asked for last is over.
    func settled() async { await looking?.value }

    /// A project's name in the menu, with where it is when another has the same.
    func title(_ project: Project) -> String {
        let twin = projects.contains { $0.path != project.path && $0.name == project.name }
        return twin ? "\(project.name) (\(shortened((project.path as NSString).deletingLastPathComponent)))" : project.name
    }
}

/// Go On in a Project: which one, and the files this chat made, each with a tick.
struct GoOnSheet: View {
    let state: PickerState
    @Bindable var editor: GoOnEditor

    /// The most files shown without scrolling.
    private static let shown = 7

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Go On in a Project").font(.title2.bold()).fixedSize()
                Spacer(minLength: 0)
                Text(editor.title).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary).help(editor.title)
            }
            .padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: 14) {
                Text("A new chat opens in the project, with a summary of this one in its composer for you to read, change and send. This chat stays where it is.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                box {
                    HStack(spacing: 12) {
                        Text("Project")
                        Spacer(minLength: 8)
                        projects
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8).frame(minHeight: 36)
                }
                if !editor.files.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Copy Along").fontWeight(.medium)
                        box { files }
                    }
                }
                if let problem = editor.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(ChatInk.warning).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack(spacing: 8) {
                if editor.going { ProgressView().controlSize(.small).accessibilityLabel("Going on") }
                Spacer()
                Button("Cancel") { state.loose.going = nil }.keyboardShortcut(.cancelAction).disabled(editor.going)
                Button("Go On There") { go() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!editor.ready)
            }
            .padding(16)
        }
        .frame(width: 540)
        .interactiveDismissDisabled(editor.going)
    }

    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quinary.opacity(0.7), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var projects: some View {
        Picker("Project", selection: Binding(get: { editor.project }, set: { editor.pick($0) })) {
            if editor.project.isEmpty { Text("Choose…").tag("") }
            ForEach(editor.projects) { Text(editor.title($0)).tag($0.path) }
            Divider()
            Button("Other Folder…") { if let path = state.loose.askFolder() { editor.pick(path) } }
        }
        .labelsHidden().fixedSize().disabled(editor.going)
        .help(editor.project.isEmpty ? "The project the chat goes on in" : shortened(editor.project))
    }

    @ViewBuilder private var files: some View {
        let list = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(editor.files.enumerated()), id: \.element.id) { index, file in
                if index > 0 { Divider().padding(.leading, 34) }
                GoOnFileRow(file: file, note: editor.left[file.name]?.words(editor.name),
                            ticked: Binding(get: { !editor.unticked.contains(file.name) },
                                            set: { if $0 { editor.unticked.remove(file.name) } else { editor.unticked.insert(file.name) } }))
            }
        }
        if editor.files.count > Self.shown { ScrollView { list }.frame(height: 236) } else { list }
    }

    private func go() {
        guard editor.ready, let chat = state.terminals.chats.first(where: { $0.id == editor.chat }) else { return }
        editor.going = true
        editor.problem = nil
        Task {
            let problem = await state.goOn(chat, in: editor.project, files: editor.ticked)
            editor.going = false
            if let problem {
                editor.problem = problem
                // What is there may be what kept it.
                editor.look()
            } else { state.loose.going = nil }
        }
    }
}

/// A file with its tick, or with why it stays out.
struct GoOnFileRow: View {
    let file: GoOnFile
    var note: String?
    @Binding var ticked: Bool

    var body: some View {
        HStack(spacing: 8) {
            if note == nil {
                Toggle(file.name, isOn: $ticked).toggleStyle(.checkbox).labelsHidden()
            } else {
                Image(systemName: "minus").foregroundStyle(.tertiary).frame(width: 14).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle).help(file.name)
                    .opacity(note == nil ? 1 : 0.55)
                // The words stay as dark as other quiet words: they are what there is to read here.
                if let note { Text(note).font(.subheadline).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            ChatCounts(added: file.added, removed: file.removed).font(.callout).opacity(note == nil ? 1 : 0.55)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// On the card of what a turn changed, in a chat without a project: Go On in a Project…, where a project's card has
/// Commit….
struct GoOnButton: View {
    nonisolated static let title = "Go On in a Project…"
    let state: PickerState
    let conversation: ChatSessionController

    var body: some View {
        if LooseChats.is(conversation.folder), let chat = state.chat(of: conversation) {
            let refusal = state.goOnRefusal(chat)
            Button(Self.title) { state.askGoOn(chat) }
                .controlSize(.small).disabled(refusal != nil)
                .help(refusal ?? "Opens a new chat in a project, with a summary of this one and the files it made")
        }
    }
}

/// At the end of a chat that went on in a project: where, and Show.
struct GoneOnLine: View {
    let state: PickerState
    let chat: OpenChat

    var body: some View {
        if let place = state.loose.went[chat.id] { GoneOnWords(name: place.name) { state.showWent(place) }.padding(.top, 14) }
    }
}
struct GoneOnWords: View {
    let name: String
    var show: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.right.circle").imageScale(.small).frame(width: 14).accessibilityHidden(true)
            Text("Went on in \(name)").lineLimit(1).truncationMode(.middle)
            // As a link is: the line around it is grey.
            Button("Show", action: show).buttonStyle(.link).foregroundStyle(Color(nsColor: .linkColor)).fixedSize().help("Shows the chat that goes on there")
        }
        .font(.callout).foregroundStyle(ChatInk.secondary)
    }
}

// MARK: - The folder's page, the welcome screen and the banner

/// The head of the folder's page, in place of a project's folder, path and branch.
struct LooseChatsIdentity: View {
    var reveal: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 34)).foregroundStyle(.secondary)
                .frame(width: 52, height: 52).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(Project(path: LooseChats.folder).name).font(.title2.bold()).foregroundStyle(.primary)
                HStack(spacing: 6) {
                    Text("Chats without a project. Files they make stay here.").lineLimit(1)
                    Button("Show in Finder", action: reveal).buttonStyle(.link).foregroundStyle(Color(nsColor: .linkColor)).fixedSize().help(shortened(LooseChats.folder))
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 2).padding(.bottom, 12)
        .textCase(nil)
    }
}

/// Just Chat, beside Open Folder… on the welcome screen. Off until the engine, the harness and the models are there.
struct JustChatButton: View {
    let state: PickerState

    var body: some View {
        Button("Just Chat") { state.chatWithoutProject() }
            .disabled(!LooseChats.ready(state.requirements))
            .help(LooseChats.need(state.requirements) ?? "Starts a chat without a project (⌃⌘N)")
    }
}

/// Over the window's page: the folder for the chats could not be made, and why.
struct LooseChatsBanner: View {
    let refusal: LooseChats.Refusal
    let close: () -> Void

    var body: some View {
        ChatBanner(symbol: "exclamationmark.triangle.fill", title: LooseChats.Refusal.title, text: refusal.reason, tone: .warning, close: close)
    }
}
