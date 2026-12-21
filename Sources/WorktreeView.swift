import SwiftUI

/// Asks for the name of a new branch, and says where its worktree goes before anything is made.
struct WorktreeSheet: View {
    @Bindable var state: PickerState
    @FocusState private var field: Bool

    var body: some View {
        let project = state.selected?.name ?? "", harness = state.harness
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("New Chat in a Worktree").font(.title2.bold())
                Spacer()
                Text(project).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: 10) {
                TextField("Branch", text: $state.worktreeDraft, prompt: Text("Name of the new branch"))
                    .labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced())
                    .autocorrectionDisabled()
                    .focused($field)
                    .disabled(state.worktreeBusy)
                    .onSubmit { state.createWorktree() }
                    .accessibilityLabel("Name of the new branch")
                Text("git makes the branch from \(state.repository.map { $0.detached ? "commit " + $0.branch : $0.branch } ?? "the current commit") "
                     + "and checks it out in a folder of its own, where \(harness.name) starts with this project's model and options. "
                     + "Changes that are not committed stay in \(project).")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let plan = state.worktreePlan {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("The worktree goes to").font(.callout).foregroundStyle(.secondary)
                        Text(shortened(plan.folder)).font(.callout.monospaced()).textSelection(.enabled)
                            .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("Folder: \(shortened(plan.folder))")
                    }
                } else if !state.worktreeProblem.isEmpty {
                    Label(state.worktreeProblem, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(ChatInk.warning).fixedSize(horizontal: false, vertical: true)
                }
                if !state.worktreeFault.isEmpty {
                    Label(state.worktreeFault, systemImage: "xmark.octagon")
                        .font(.callout).foregroundStyle(ChatInk.warning).textSelection(.enabled)
                        .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack {
                if state.worktreeBusy {
                    ProgressView().controlSize(.small)
                    Text("git is checking out the files…").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                    .disabled(state.worktreeBusy)
                Button("Create and Start") { state.createWorktree() }.keyboardShortcut(.defaultAction)
                    .disabled(state.worktreePlan == nil || state.worktreeBusy)
            }.padding(16)
        }
        .frame(width: 540)
        .onAppear { field = true }
    }
}
