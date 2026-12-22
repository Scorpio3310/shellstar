import AppKit
import SwiftUI

// My Tasks in the benchmark's window: the person's own tasks as one of its choices, with what can be done with each, and
// what a result of theirs offers (see BenchOwn.swift).

/// What is asked about one of the tasks.
struct OwnQuestion: Equatable, Identifiable {
    enum Kind: Equatable { case rename, delete }
    var kind: Kind
    var id: String
    var title: String
}
/// Trying a task again, as when it was kept. It stays among the tasks however that goes.
struct OwnAgain: Equatable, Identifiable {
    var id: String
    var title: String
    var phase: KeepTaskEditor.Phase
}

extension BenchWindowModel {
    /// The suites a result may be of: the app's and the person's.
    var all: [BenchSuite] { suites + [ownSuite].compactMap { $0 } }
    var ownSuite: BenchSuite? { own.map { BenchOwn.suite(listing.tasks, in: $0.root) } }
    /// Reads the tasks from the disk, also those kept from a chat since.
    func readOwn() {
        guard let own else { return }
        let now = own.list()
        if now != listing { listing = now }
    }
    /// Which chats a result's tasks came from. Nil for the app's own tasks.
    func origins(of result: BenchResult) -> String? {
        guard result.suite.own else { return nil }
        return OwnNote.origins(listing.tasks.filter { result.suite.tasks.contains($0.id) })
    }

    /// Nothing of a task changes while a benchmark runs, which may be on it.
    var ownLocked: Bool { coordinator.phase.busy || trial != nil }
    func rename(_ question: OwnQuestion, to title: String) {
        guard let own, !ownLocked else { return }
        do { try own.rename(question.id, title) } catch { notice = error.localizedDescription }
        readOwn()
    }
    /// For good: a copy of the person's code does not go to the Trash. Its results stay.
    func delete(_ question: OwnQuestion) {
        guard let own, !ownLocked else { return }
        do { try own.delete(question.id) } catch { notice = error.localizedDescription }
        // What its runs changed is its code too.
        if !own.list().tasks.contains(where: { $0.task.id == question.id }) { archive.forget(task: question.id) }
        readOwn()
    }

    func tryAgain(_ task: OwnTask) {
        guard !ownLocked else { return }
        let stop = CheckStop(), coordinator = coordinator
        trial = stop
        again = OwnAgain(id: task.id, title: task.title, phase: .trying(.without))
        Task {
            var end = OwnTrial.End.refused(OwnRefusal("Not tried", "The places that hold its answer are not known."))
            if let places = await coordinator.places([task]) {
                let runner = coordinator.runner
                let environment = runner.environment.filter { key, _ in !ChatEnvironment.foreign.contains(key) && !ChatEnvironment.foreignPrefixes.contains(where: key.hasPrefix) }
                let trial = OwnTrial(shell: runner.shell, environment: environment, root: runner.root, hidden: runner.hidden + places.all)
                end = await trial.run(task, stop: stop) { [weak self] step in await self?.said(step, stop) }
            }
            guard trial === stop else { return }
            trial = nil
            switch end {
            case .good: again?.phase = .kept(listing.tasks.count)
            case .refused(let why): again?.phase = .refused(why.again)
            case .stopped: again = nil
            }
        }
    }
    private func said(_ step: OwnTrial.Step, _ stop: CheckStop) { if trial === stop { again?.phase = .trying(step) } }
    /// Stop, or the sheet closed.
    func stopTrying() {
        trial?.set(.person)
        if trial == nil { again = nil }
    }
}

extension OwnRefusal {
    /// The same of a task that was kept before and stays: "The check passes without the change too".
    var again: OwnRefusal {
        let start = "Not kept: "
        guard title.hasPrefix(start) else { return self }
        let words = title.dropFirst(start.count)
        return OwnRefusal(words.prefix(1).uppercased() + words.dropFirst(), text + " The task is still in My Tasks.", output: output)
    }
}

/// My Tasks, on a line of its own under the app's suites, and the tasks themselves while it is chosen.
struct OwnTasksRows: View {
    let model: BenchWindowModel

    var body: some View {
        @Bindable var model = model
        Picker("My Tasks", selection: $model.suiteChoice) {
            Text("\(model.name(.own))   \(Text(model.detail(.own)).foregroundStyle(.secondary))").tag(BenchWindowModel.SuiteChoice.own)
        }
        .pickerStyle(.radioGroup).labelsHidden()
        .help("Turns of your chats that you kept as tasks. They stay on this Mac.")
        if model.suiteChoice == .own, let own = model.own {
            OwnTasksList(listing: model.listing, root: own.root, locked: model.ownLocked, actions: .init(
                tryAgain: { model.tryAgain($0) }, rename: { model.asked = OwnQuestion(kind: .rename, id: $0.id, title: $0.title) },
                show: { NSWorkspace.shared.activateFileViewerSelecting([$0]) }, delete: { model.asked = OwnQuestion(kind: .delete, id: $0, title: $1) }))
        }
    }
}

/// What the window asks about one of the person's tasks, and how trying one again goes.
struct OwnQuestions: ViewModifier {
    let model: BenchWindowModel
    @State private var name = ""

    func body(content: Content) -> some View {
        @Bindable var model = model
        func asks(_ kind: OwnQuestion.Kind) -> Binding<Bool> { Binding(get: { model.asked?.kind == kind }, set: { if !$0, model.asked?.kind == kind { model.asked = nil } }) }
        return content
            .onChange(of: model.asked) { _, asked in if asked?.kind == .rename { name = asked?.title ?? "" } }
            .alert("Rename the task", isPresented: asks(.rename), presenting: model.asked) { question in
                TextField("Name", text: $name)
                Button("Rename") { model.rename(question, to: name) }.disabled(BenchOwn.name(name) == nil).keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete “\(model.asked?.title ?? "")” for good?", isPresented: asks(.delete), presenting: model.asked) { question in
                Button("Delete", role: .destructive) { model.delete(question) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its copy of the project's code goes. Your project and the results stay.")
            }
            .sheet(item: Binding(get: { model.again }, set: { if $0 == nil { model.stopTrying() } })) { again in
                VStack(alignment: .leading, spacing: 16) {
                    Text(again.title).font(.title2.bold()).lineLimit(1).truncationMode(.tail)
                    OwnTrialView(phase: again.phase, again: true, stop: { model.stopTrying() }, close: { model.again = nil })
                }
                .padding(18).frame(width: KeepTaskSheet.width)
                .interactiveDismissDisabled(model.ownLocked)
            }
    }
}

/// The items of an Export menu: the app's kinds, or for the person's own tasks the two that hold no code.
struct BenchExportItems: View {
    let result: BenchResult
    let export: @MainActor (BenchExport.Kind) -> Void

    var body: some View {
        if result.suite.own {
            OwnExportItems(tasks: result.suite.tasks.count, export: export)
        } else {
            ForEach(BenchExport.Kind.allCases, id: \.self) { kind in Button(kind.title + "…") { export(kind) } }
        }
    }
}
