import SwiftUI

// The window without a project. It is the page of the chats without a project (ProjectPage.swift), which stands there before Chats
// is in the list and before its folder is made: one writes at once, whatever is still missing. What is missing is said in the line
// under the field, as on every page (ProjectWord.swift). Under it is the way to a folder, and at the foot what helps a first start.

extension PickerState {
    /// The page of the chats without a project is shown before there are any: Chats is not in the list, and nothing of it is on the
    /// disk before its first chat begins (`beginChats`). Its row stands in the sidebar all the same.
    var unmade: Bool { unmade(path) }
    func unmade(_ folder: String) -> Bool { !folder.isEmpty && LooseChats.is(folder) && !projects.contains { $0.path == folder } }
    /// That page stands for a window without a project.
    var starts: Bool { unmade && projects.isEmpty }
    /// No project is chosen: there is none, or the chosen one has gone. The page is there to write on.
    func standAtStart() {
        guard selected == nil, filter.isEmpty else { return }
        path = LooseChats.folder
        drafts.focus = path
    }
    /// The first chat has all it needs. Until then nothing is made for it.
    var startsNow: Bool { harness.unavailable.isEmpty && harness.installed && catalog.state == .ready && chosen?.blocked == false }

    /// Two harnesses or more and a model to give them: the benchmark can say which does best on it.
    var comparesHarnesses: Bool {
        harnesses.filter(\.usable).count > 1 && requirements.contains { $0.kind == .models && $0.met }
    }
}

/// What the window offers for the app's notifications. Nothing where the app can't tell, as in the checks, where they are on, and
/// where the person turned them off in Settings.
enum NotificationOffer: Equatable {
    /// macOS hasn't asked yet.
    case allow
    /// They are off in System Settings.
    case systemSettings

    static func of(_ leave: PickerState.NotificationLeave, appOn: Bool) -> NotificationOffer? {
        switch leave {
        case .notAsked where appOn: .allow
        case .denied where appOn: .systemSettings
        default: nil
        }
    }
}

/// Over the field, where a project's page has its name.
struct StartTitle: View {
    static let words = "What would you like to do?"
    @Environment(\.chatType) private var type

    var body: some View {
        Text(Self.words)
            .font(.system(size: type.words + 9, weight: .semibold))
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Aster stands at the field's other end.
            .padding(.leading, ProjectPage.inset).padding(.trailing, AsterPlace.end + 90)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Claude Code's own settings files that send its chats elsewhere, a line each, under the field.
struct StartOverrides: View {
    let state: PickerState

    var body: some View {
        if state.tool == Harness.standard {
            ForEach(state.claudeOverrides) { item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        ProjectSignView(sign: .symbol("exclamationmark.triangle.fill"))
                        Text(item.line).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(ChatInk.warning).help(item.effect(state.engine.name) + " " + ClaudeOverride.why(state.engine.name))
                    ClaudeOverrideActions(state: state, item: item).controlSize(.small).padding(.vertical, -3)
                }
                .foregroundStyle(.primary).accessibilityElement(children: .contain)
            }
        }
    }
}

/// The other way to begin, under the field.
struct StartFolder: View {
    let state: PickerState

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Or work in a folder").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Button("Open Folder…") { state.chooseFolder() }.help("Choose the folder of your first project (⌘O)")
            Text("or drop one on this window").font(.system(size: 13)).foregroundStyle(ChatInk.secondary)
        }
        .lineLimit(1).padding(.horizontal, ProjectPage.inset).padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// At the window's foot, quiet: what looks after the engine, the harnesses and the Mac.
struct StartFoot: View {
    let state: PickerState

    var body: some View {
        HStack(spacing: 18) {
            link(CheckSetupWindow.menuTitle, "Checks the engine, the model, the harnesses and this Mac (⇧⌘K)") { state.openCheckSetup(nil, nil, nil) }
            if state.comparesHarnesses {
                link("Compare Harnesses…", "Opens the Harness Benchmark, which gives each harness the same tasks on your model") { state.openBenchmark() }
            }
            switch NotificationOffer.of(state.notificationLeave, appOn: state.notifications) {
            case .allow: link("Allow Notifications…", "macOS asks whether \(appName) may say when a chat waits for you, finishes or stops while you are elsewhere") { state.askNotifications() }
            case .systemSettings: link("Notifications Are Off…", "Opens System Settings › Notifications, where they are off for \(appName)") { state.openNotificationSettings() }
            case nil: EmptyView()
            }
            link("First Steps…", "The model, the harness and how it looks, one step at a time") { state.openFirstSteps() }.disabled(!state.opensFirstSteps && state.firstStep == nil)
        }
        .font(.system(size: ProjectLineType.size)).lineLimit(1)
        .frame(maxWidth: .infinity).padding(.horizontal, ChatColumn.margin).padding(.top, 8).padding(.bottom, 14)
        .background(ChatColumn.page)
    }

    private func link(_ title: String, _ help: String, _ act: @escaping () -> Void) -> some View {
        Button(title, action: act).buttonStyle(ProjectChoiceStyle()).foregroundStyle(ChatInk.secondary).fixedSize().help(help)
    }
}
