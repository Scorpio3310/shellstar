import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The field under the conversation: the message, files to send with it, the model and the mode for the next message,
/// and Send, which is Stop while a turn runs.
struct ChatComposer: View {
    let state: PickerState
    let chat: OpenChat
    @Bindable var conversation: ChatSessionController
    @State private var attachments: [ChatAttachment] = []
    @FocusState private var focused: Bool

    var body: some View {
        let action = ChatComposerAction.of(conversation.status, draft: conversation.draft, attachments: attachments.count)
        VStack(alignment: .leading, spacing: 10) {
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(attachments, id: \.path) { file in
                            HStack(spacing: 4) {
                                Image(systemName: file.kind == .image ? "photo" : "doc").foregroundStyle(.secondary)
                                Text(URL(fileURLWithPath: file.path).lastPathComponent).lineLimit(1)
                                Button("Remove", systemImage: "xmark.circle.fill") { attachments.removeAll { $0.path == file.path } }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                            }
                            .font(.caption)
                            .padding(.leading, 8).padding(.trailing, 4).padding(.vertical, 3)
                            .background(ChatColumn.well, in: Capsule())
                        }
                    }
                }
            }
            TextField("Reply to \(chat.harness.name)…", text: $conversation.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1 ... 10)
                .focused($focused)
                .onSubmit { send() }
                .accessibilityLabel("Message to \(chat.harness.name)")
            HStack(spacing: 6) {
                Button("Add Files…", systemImage: "plus") { attach() }
                    .labelStyle(.iconOnly)
                    .help("Add files or pictures to the message")
                ChatModelMenu(state: state, conversation: conversation)
                ChatModeMenu(state: state, conversation: conversation)
                Spacer(minLength: 4)
                if action == .stop {
                    Button { chat.interrupt() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ChatColumn.page)
                            .frame(width: 26, height: 26)
                            .background(Color.primary, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop (⌘.)")
                    .accessibilityLabel("Stop")
                } else {
                    Button { send() } label: {
                        Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(action == .send ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                            .frame(width: 26, height: 26)
                            .background(action == .send ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ChatColumn.well), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(action != .send)
                    .help("Send (Return)")
                    .accessibilityLabel("Send")
                }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .font(.callout)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 9)
        .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(focused ? 0.2 : 0.12)))
        .shadow(color: .black.opacity(0.07), radius: 10, y: 3)
        .defaultFocus($focused, true)
        .onAppear { focused = true }
    }

    private func send() {
        let files = attachments
        guard ChatComposerAction.of(conversation.status, draft: conversation.draft, attachments: files.count) == .send else { return }
        attachments = []
        Task {
            do { try await conversation.submit(attachments: files) } catch {
                attachments = files
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: chat.folder)
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !attachments.contains(where: { $0.path == url.path }) {
            let image = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
            attachments.append(ChatAttachment(path: url.path, kind: image ? .image : .file))
        }
    }
}

/// The model for the next message: the engine's models, each with its context and whether it is loaded.
struct ChatModelMenu: View {
    let state: PickerState
    let conversation: ChatSessionController

    var body: some View {
        let current = conversation.model, models = state.catalog.models.filter { !$0.blocked }
        Menu {
            Section(state.engine.name) {
                ForEach(models) { model in
                    Toggle(isOn: Binding(get: { model.id == current }, set: { if $0 { choose(model.id) } })) {
                        Text(model.id)
                        Text(Self.note(model))
                    }
                }
            }
            if models.isEmpty { Text("\(state.engine.name) lists no models").foregroundStyle(.secondary) }
            // As far as the harness takes one here: the engine says which.
            if !conversation.efforts.isEmpty {
                Divider()
                Menu {
                    ForEach(conversation.efforts, id: \.self) { effort in
                        Toggle(effort.capitalized, isOn: Binding(get: { conversation.effort == effort }, set: { if $0 { choose(effort: effort) } }))
                    }
                } label: {
                    Text("Effort")
                    Text(conversation.effort?.capitalized ?? "Default")
                }
            }
        } label: {
            ChatMenuLabel(title: current.isEmpty ? "Model" : current, symbol: "cube")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .help("The model for the next message")
        .accessibilityLabel("Model")
        .accessibilityValue(current)
    }

    /// "128K · loaded".
    static func note(_ model: Model) -> String {
        [model.limit.map(Catalog.size), model.loading ? "loading" : model.loaded ? "loaded" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private func choose(effort: String) {
        Task {
            do { try await conversation.setEffort(effort) } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func choose(_ model: String) {
        Task {
            do { try await conversation.setModel(model) } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// How far the harness may go without asking, in its own words.
struct ChatModeMenu: View {
    let state: PickerState
    let conversation: ChatSessionController

    var body: some View {
        let current = ChatPermissionMode.named(conversation.permission, harness: conversation.harness)
        Menu {
            ForEach(ChatPermissionMode.modes(conversation.harness)) { mode in
                Toggle(isOn: Binding(get: { mode.permission == current.permission }, set: { if $0 { choose(mode.permission) } })) {
                    Text(mode.title)
                    if let note = mode.note { Text(note) }
                }
            }
        } label: {
            ChatMenuLabel(title: current.title, symbol: current.symbol)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Mode")
        .accessibilityValue(current.title)
        .help("How far \(state.harness(conversation.harness).name) may go without asking")
    }

    private func choose(_ permission: ChatPermission) {
        Task {
            do { try await conversation.setPermission(permission) } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// A menu in the composer, quiet until it is used: its symbol, what is chosen and the up and down chevrons of a pop-up.
struct ChatMenuLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).imageScale(.small)
            Text(title).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.horizontal, 6).frame(height: 24)
        .contentShape(Rectangle())
    }
}

/// Under a turn at work: what it does, the model's speed, and how long the turn has run.
struct ChatProgressLine: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let speed = state.status(of: chat).first { $0.kind == .speed }?.text
            let elapsed = conversation.turnBegan.map { context.date.timeIntervalSince($0) }
            HStack(spacing: 6) {
                Image(systemName: "sparkle").symbolEffect(.pulse, options: .repeating).foregroundStyle(.tint)
                Text(ChatProgress.line(ChatProgress.doing(conversation.transcript.openTurn), speed: speed, elapsed: elapsed))
                    .monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
