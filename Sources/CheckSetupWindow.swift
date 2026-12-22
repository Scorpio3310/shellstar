import AppKit
import SwiftUI

/// Window › Check Setup…: one window that checks what a project's chats need, from the engine to the Mac's memory.
@MainActor enum CheckSetupWindow {
    static let title = "Check Setup"
    static let menuTitle = "Check Setup…"
    static let size = CGSize(width: 780, height: 760)
    static let minimum = CGSize(width: 600, height: 460)
    static let autosave = "ShellstarCheckSetup"
    static let shortcut = (key: "k", modifiers: NSEvent.ModifierFlags([.command, .shift]))

    static func make(model: CheckSetupModel, appearance: NSAppearance? = nil, size: CGSize = size) -> NSWindow {
        let window = LauncherWindow.make(root: CheckSetupView(model: model), size: size, appearance: appearance, minimum: minimum)
        window.title = title
        window.center()
        window.setFrameAutosaveName(autosave)
        return window
    }
}

/// Check Setup… for a chat that stopped: its project, or what the chat itself runs on where that is another engine.
struct CheckSetupButton: View {
    let state: PickerState
    let chat: OpenChat
    var body: some View {
        Button(CheckSetupWindow.menuTitle) { state.checkSetup(of: chat) }
            .help("Checks this \(state.checked(chat) == nil ? "project" : "chat")'s engine, model and harness")
    }
}

struct CheckSetupView: View {
    let model: CheckSetupModel

    var body: some View {
        TimelineView(.everyMinute) { context in
            Form {
                if let report = model.report {
                    ForEach(Array(report.sections.enumerated()), id: \.element.id) { index, section in
                        Section {
                            ForEach(section.rows) { row in CheckRowView(model: model, row: row) }
                        } header: {
                            VStack(alignment: .leading, spacing: 18) {
                                if index == 0 { CheckSummary(model: model, report: report) }
                                Text(section.title)
                            }
                        }
                    }
                } else {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Checking \(model.subject.name)…").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(CheckSetupWindow.title)
            .navigationSubtitle(model.checked(at: context.date))
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                CheckSubjectMenu(model: model)
                Button("Check Again") { model.start() }
                    .disabled(model.running && model.report?.busy != false)
                    .help("Checks this project again: the engine, the model, the harnesses and the Mac")
            }
        }
        .frame(minWidth: CheckSetupWindow.minimum.width, minHeight: CheckSetupWindow.minimum.height)
    }
}

/// The project and harness checked, on the right of the title.
struct CheckSubjectMenu: View {
    let model: CheckSetupModel
    var body: some View {
        Menu {
            Section("Project") {
                ForEach(model.subjects, id: \.path) { subject in
                    Toggle(subject.name + " · " + Harness.named(subject.tool).name, isOn: Binding(
                        get: { model.subject.path == subject.path },
                        set: { if $0 { model.choose(path: subject.path) } }))
                }
            }
            Section("Harness") {
                ForEach(model.harnesses, id: \.id) { harness in
                    Toggle(harness.name, isOn: Binding(
                        get: { model.subject.tool == harness.id },
                        set: { if $0 { model.choose(path: model.subject.path, tool: harness.id) } }))
                }
            }
        } label: {
            Text(model.label)
        }
        .fixedSize()
        .help("The project and harness checked, with the project's engine and model")
        .accessibilityLabel("Checked")
        .accessibilityValue(model.label)
    }
}

/// "2 things to look at", with what was checked under it.
struct CheckSummary: View {
    let model: CheckSetupModel
    let report: CheckReport
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if report.count(.attention) > 0 {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if report.busy {
                    ProgressView().controlSize(.regular)
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            .font(.system(size: 28))
            .frame(width: 34)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.headline).font(.title3.weight(.semibold)).foregroundStyle(.primary)
                Text(report.tally).font(.callout).fontWeight(.regular).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.fault.isEmpty {
                    Text(model.fault).font(.callout).fontWeight(.regular).foregroundStyle(ChatInk.critical).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }
}

/// One check: its mark, what it found in a line, and on the right a value or what can be done.
struct CheckRowView: View {
    let model: CheckSetupModel
    let row: CheckRow

    private var open: Bool { model.expanded.contains(row.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent {
                HStack(spacing: 8) {
                    if !row.value.isEmpty { Text(row.value).foregroundStyle(.secondary).monospacedDigit() }
                    ForEach(row.actions, id: \.self) { action in CheckActionButton(model: model, action: action) }
                    if !row.explanation.isEmpty {
                        Button(open ? "Hide" : "Explain") {
                            if open { model.expanded.remove(row.id) } else { model.expanded.insert(row.id) }
                        }
                        .help(open ? "Hides the explanation" : "Says more about this, and what can be done")
                    }
                }
                .fixedSize()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).fixedSize(horizontal: false, vertical: true)
                        if !row.detail.isEmpty {
                            Text(row.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } icon: {
                    CheckMark(row: row)
                }
            }
            if open {
                CheckExplanation(model: model, row: row)
                    .padding(.leading, 28)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct CheckMark: View {
    let row: CheckRow
    var body: some View {
        Group {
            if row.busy {
                ProgressView().controlSize(.small)
            } else {
                switch row.verdict {
                case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green)
                case .attention: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .update: Image(systemName: "arrow.up.circle.fill").foregroundStyle(.white, .blue)
                case .unchecked: Image(systemName: "minus.circle.fill").foregroundStyle(.white, .gray)
                }
            }
        }
        .font(.system(size: 17))
        .accessibilityLabel(said)
    }
    private var said: String {
        if row.busy { return "Checking" }
        return switch row.verdict {
        case .passed: "Passed"
        case .attention: "To look at"
        case .update: "Update"
        case .unchecked: "Not checked"
        }
    }
}

/// What Explain opens: the longer story, with the row's safe fixes.
struct CheckExplanation: View {
    let model: CheckSetupModel
    let row: CheckRow
    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            Text(row.explanation)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if !row.fixes.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(row.fixes.enumerated()), id: \.element) { index, action in
                        CheckActionButton(model: model, action: action, primary: index == row.fixes.count - 1)
                    }
                }
            }
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }
}

struct CheckActionButton: View {
    let model: CheckSetupModel
    let action: CheckAction
    var primary = false
    var body: some View {
        let busy = model.acting == action
        Group {
            if primary {
                Button(action.title) { model.perform(action) }.buttonStyle(.borderedProminent)
            } else {
                Button(busy ? "Loading…" : action.title) { model.perform(action) }
            }
        }
        .disabled(model.acting != nil)
        .help(help)
    }
    private var help: String {
        switch action {
        case .load: "Loads the model now, then checks again"
        case .loadAndTest: "Loads the model, then sends it the tool-call test"
        case .test: "Sends the model one short request with a test tool"
        case .update(let id): "Runs \(Harness.named(id).name)'s own update in the window, after asking"
        case .tryChat(let id): "New \(Harness.named(id).name) chats begin in the Chat view again"
        case .window(let size): "Starts this project's chats with a \(Catalog.size(size)) window, in its launch options"
        case .launchOptions: "Shows this project's launch options in the window"
        case .reveal(let path): "Shows \(shortened(path)) in Finder"
        case .open(let path): "Opens \(shortened(path)) in the app that opens it"
        }
    }
}
