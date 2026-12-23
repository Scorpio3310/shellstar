import SwiftUI

/// Names the branch of the worktree that the page's next chat is to work in, and says where that goes. Nothing is made here:
/// it is made as the message is sent.
struct WorktreeSheet: View {
    @Bindable var state: PickerState
    @FocusState private var field: Bool

    var body: some View {
        let project = state.selected?.name ?? "", harness = state.harness
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("New Worktree").font(.title2.bold())
                Spacer()
                Text(project).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: 10) {
                TextField("Branch", text: $state.worktreeDraft, prompt: Text("Name of the new branch"))
                    .labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced())
                    .autocorrectionDisabled()
                    .focused($field)
                    .onSubmit { state.nameWorktree() }
                    .accessibilityLabel("Name of the new branch")
                Text("When you send the message, git makes the branch from \(state.repository.map { $0.detached ? "commit " + $0.branch : $0.branch } ?? "the current commit") "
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
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                Button("Use This Name") { state.nameWorktree() }.keyboardShortcut(.defaultAction).disabled(state.worktreePlan == nil)
            }.padding(16)
        }
        .frame(width: 540)
        .onAppear { field = true }
    }
}
