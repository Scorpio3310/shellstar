import AppKit
import SwiftUI

// How the First Steps look: words and choices at the left, a living piece of the app at the right (FirstStepsPane.swift), in the
// window itself, which has its sidebar back once they are over.

/// What the window has in it: the steps, or everything else.
struct MainView: View {
    let state: PickerState

    var body: some View {
        Group {
            if state.firstStep != nil { FirstStepsView(state: state) } else { PickerView(state: state) }
        }
        // Something was opened over them.
        .onChange(of: state.firstStep == nil) { _, gone in if gone { state.firstStepsGiveWay() } }
    }
}

struct FirstStepsView: View {
    let state: PickerState
    @Environment(\.accessibilityReduceMotion) private var still
    @AccessibilityFocusState private var titled: Bool

    /// The words' column, and what it is in a window near its narrowest.
    static func column(_ width: CGFloat) -> CGFloat { width < 810 ? 312 : 344 }
    /// The head is as tall as the bar with the window's three buttons.
    static let head: CGFloat = 52
    @State private var full = false
    /// The words' column stands a little back, as the sidebar does.
    static let ground = ChatColumn.tone(NSColor(white: 0.965, alpha: 1), NSColor(white: 0.15, alpha: 1))

    var body: some View {
        let step = state.firstStep ?? .model
        GeometryReader { room in
            HStack(spacing: 0) {
                left(step).frame(width: Self.column(room.size.width)).background(Self.ground)
                Rectangle().fill(ChatColumn.line).frame(width: 1)
                FirstStepsPane(state: state, step: step).frame(maxWidth: .infinity, maxHeight: .infinity).background(ChatColumn.page)
            }
        }
        // In full screen the window's bar lies over what is under it, and the count of the steps would be: there they begin below it.
        .ignoresSafeArea(.container, edges: full ? [] : .top)
        .navigationTitle(appName).toolbar(removing: .title)
        // A bar with nothing in it, which keeps the window's three buttons where they stand over the sidebar.
        .toolbar { ToolbarItem(placement: .primaryAction) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }.sharedBackgroundVisibility(.hidden) }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background { FirstTitleBar(full: $full) }
        .environment(\.chatType, .beside(terminal: state.terminals.fontSize, reading: state.reading))
        .sheet(isPresented: Binding(get: { state.screen == .models }, set: { if !$0, state.screen == .models { state.show(.projects) } })) { ModelBrowser(state: state) }
        .modifier(UnloadConfirmation(state: state, screen: .projects))
        .modifier(FirstQuestions(state: state))
        .modifier(InstallNote(state: state))
        .modifier(FirstModelNote(state: state))
        .dropDestination(for: URL.self) { urls, _ in state.open(urls) }
        // With each answer of the engine, and as the person goes on: what they have not chosen is chosen for them.
        .task(id: Answer(state)) { state.settleFirstSteps() }
        .task(id: step == .model) {
            var looked = false
            while step == .model, !Task.isCancelled {
                // Each look starts a shell: not while the person is somewhere else. Back from the Terminal app they have the answer soon.
                if !looked || NSApp.isActive { await state.lookForFirstSteps() }
                looked = true
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onChange(of: state.endpoint) { state.takeFirstServer() }
        .onChange(of: state.installRequest?.id) { _, id in if let id { state.firstSteps.awaited = id } }
        .onChange(of: step) { _, now in
            let place = state.firstStepsPlace(now)
            AccessibilityNotification.Announcement("Step \(place.at) of \(place.of). \(now.title)").post()
            titled = true
        }
    }

    /// What the choices hang on.
    private struct Answer: Equatable {
        var step: FirstStep?, state: String, models: [String], found: [String]?, tool: String, engine: String
        @MainActor init(_ state: PickerState) {
            (step, self.state, models) = (state.firstStep, "\(state.catalog.state)", state.catalog.models.map { "\($0.id) \($0.blocked)" })
            (found, tool, engine) = (state.firstStepsFound?.filter(\.usable).map(\.id), state.tool, state.engine.identity)
        }
    }

    // MARK: The words' column

    private func left(_ step: FirstStep) -> some View {
        VStack(spacing: 0) {
            head(step)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if step == .model {
                        Text("Welcome to \(appName).").fontWeight(.semibold)
                        Text("Coding agents, on models that run on your Mac.").foregroundStyle(ChatInk.secondary).padding(.bottom, 10)
                    }
                    Text(step.title).font(.system(size: 21, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader).accessibilityFocused($titled)
                    Group {
                        switch step {
                        case .model: FirstModelStep(state: state)
                        case .place: FirstPlaceStep(state: state)
                        case .look: FirstLookStep(state: state)
                        case .network: FirstNetworkStep(state: state)
                        case .begin: FirstBeginStep(state: state)
                        }
                    }
                    .padding(.top, step == .model ? 11 : 8)
                    FirstNotice(state: state)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Clipped it ends under the head. Else macOS lets it go on under the window's bar, and blurs what stands there: the count.
            .scrollEdgeEffectHidden(true, for: .top).clipped()
            // Each step begins at its top.
            .id(step)
            foot(step)
        }
        .font(.system(size: 13))
    }

    private func head(_ step: FirstStep) -> some View {
        let place = state.firstStepsPlace(step)
        return HStack(spacing: 9) {
            Spacer(minLength: 0)
            Text("\(place.at) of \(place.of)").font(.system(size: 12)).monospacedDigit().foregroundStyle(ChatInk.secondary)
            FirstBars(at: place.at, of: place.of).frame(width: CGFloat(place.of) * 22 - 4)
        }
        .padding(.horizontal, 24).frame(height: Self.head)
        .accessibilityElement(children: .ignore).accessibilityLabel("Step \(place.at) of \(place.of)")
        .animation(still ? nil : ChatMotion.snappy, value: place.of)
    }

    private func foot(_ step: FirstStep) -> some View {
        HStack(spacing: 8) {
            Button(state.firstSteps.again ? "Close" : "Later") { state.leaveFirstSteps() }
                .buttonStyle(ProjectChoiceStyle()).foregroundStyle(ChatInk.secondary).padding(.leading, -4)
                .help(state.firstSteps.again ? "Goes back to where you were. What you changed holds." : "What you chose holds. A card in the sidebar goes on from here.")
            Spacer(minLength: 0)
            if step != .model { Button("Back") { state.previousFirstStep() }.help("Shows the step before") }
            if step != .begin {
                Button("Continue") { state.nextFirstStep() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else if state.firstSteps.begins == .folder {
                Button("Open Folder…") { state.folderFromFirstSteps() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .help("Choose the folder of your first project")
            } else {
                let begins = FirstBeginStep.lacks(state) == nil ? "Start Chatting" : "Done"
                Button(begins) { state.chatFromFirstSteps() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large).lineLimit(1).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 18)
    }
}

/// The questions that the window asks, which hang on `PickerView` and would be asked nowhere while the steps stand in its place: of an
/// endpoint outside this Mac (Allow…, in the model's panel), and of the chats that go on behind a repeat.
private struct FirstQuestions: ViewModifier {
    let state: PickerState
    func body(content: Content) -> some View {
        content.modifier(OutsideConfirmation(state: state))
            .modifier(CloseConfirmation(state: state)).modifier(MoveConfirmation(state: state)).modifier(BlockConfirmation(state: state))
            .modifier(OlderConfirmation(state: state)).modifier(GatewayConfirmation(state: state))
            .modifier(UnloadOthersConfirmation(state: state)).modifier(UpdateConfirmation(state: state))
    }
}

/// No line under the window's bar while the steps are there: the right side draws its own. And on macOS 26 no ground of the bar's: it lies
/// over the head of the steps, whatever the toolbar's background is told, unless the window says that its bar is clear.
private struct FirstTitleBar: NSViewRepresentable {
    /// Whether the window is in full screen.
    @Binding var full: Bool
    final class Look: NSView {
        var tell: (Bool) -> Void = { _ in }
        private weak var changed: NSWindow?
        private var heard: [NSObjectProtocol] = []
        private var was = NSTitlebarSeparatorStyle.automatic
        override func viewWillMove(toWindow next: NSWindow?) {
            super.viewWillMove(toWindow: next)
            changed?.titlebarSeparatorStyle = was
            if #unavailable(macOS 27) { changed?.titlebarAppearsTransparent = false }
            changed = next
            if let next { (was, next.titlebarSeparatorStyle) = (next.titlebarSeparatorStyle, .none) }
            if #unavailable(macOS 27) { next?.titlebarAppearsTransparent = true }
            heard.forEach(NotificationCenter.default.removeObserver)
            heard = next.map { next in
                [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.didExitFullScreenNotification, false)].map { name, full in
                    NotificationCenter.default.addObserver(forName: name, object: next, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.tell(full) } }
                }
            } ?? []
            let now = next?.styleMask.contains(.fullScreen) == true
            DispatchQueue.main.async { [weak self] in self?.tell(now) }
        }
    }
    func makeNSView(context: Context) -> Look {
        let look = Look()
        look.tell = { if full != $0 { full = $0 } }
        return look
    }
    func updateNSView(_ view: Look, context: Context) {}
}

/// How far one is: a short bar for each step.
struct FirstBars: View {
    let at: Int, of: Int
    /// Whether the one it is at is open.
    var opens = true
    var body: some View {
        HStack(spacing: 4) {
            ForEach(1 ... max(1, of), id: \.self) { bar in
                Capsule().fill(.primary.opacity(bar == at && opens ? 0.9 : bar < at ? 0.45 : 0.16)).frame(maxWidth: .infinity).frame(height: 4)
            }
        }
        .accessibilityHidden(true)
    }
}

/// What the window has to say meanwhile, such as an engine that didn't start or a setting that couldn't be saved.
private struct FirstNotice: View {
    let state: PickerState
    var body: some View {
        let words = state.settingsNotice.isEmpty ? state.notice : state.settingsNotice
        if !words.isEmpty {
            Label(words, systemImage: "info.circle").font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 14)
        }
    }
}

// MARK: - The pieces of the column

/// A quiet line of words under a choice.
struct FirstLine: View {
    let words: String
    var tone: AnyShapeStyle = AnyShapeStyle(ChatInk.secondary)
    init(_ words: String, warns: Bool = false) { (self.words, tone) = (words, warns ? AnyShapeStyle(ChatInk.warning) : AnyShapeStyle(ChatInk.secondary)) }
    var body: some View { Text(words).font(.system(size: 12)).foregroundStyle(tone).fixedSize(horizontal: false, vertical: true) }
}

/// Rows in one frame.
struct FirstBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FirstCard.ground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ChatColumn.line))
    }
}

/// A row of a list that is chosen from: a click takes it, and so do the arrow keys once Tab has come to the list.
struct FirstRow: View {
    let name: String
    var line = "", warns = false
    /// At the end, one or two short words over one another.
    var end = "", under = ""
    /// Nil: it is the only one, and there is nothing to choose.
    var chosen: Bool?
    /// Why it can't be chosen.
    var refusal: String?
    var symbol = "circle"
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: chosen.map { $0 ? "checkmark.circle.fill" : "circle" } ?? symbol)
                    .foregroundStyle(chosen == true ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ChatInk.secondary)).frame(width: 15).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    if let words = refusal ?? (line.isEmpty ? nil : line) { FirstLine(words, warns: warns && refusal == nil) }
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    if !end.isEmpty { Text(end) }
                    if !under.isEmpty { Text(under) }
                }
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(ChatInk.secondary).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 11).padding(.vertical, 6).frame(minHeight: 32)
            .opacity(refusal == nil ? 1 : 0.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .allowsHitTesting(refusal == nil && chosen != nil)
        .help(name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name, refusal ?? line, end, under.isEmpty ? "" : "context " + under].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(chosen == true ? [.isButton, .isSelected] : chosen == nil || refusal != nil ? .isStaticText : .isButton)
        .accessibilityAction { if refusal == nil, chosen != nil { choose() } }
    }
}

/// The arrow keys go through the rows that can be chosen, and choose as they go.
struct FirstKeys: ViewModifier {
    let ids: [String], chosen: String?
    let choose: (String) -> Void
    @FocusState private var keyed: Bool
    /// The keys came with Tab. After a click the ring would only say where the pointer was.
    @State private var ringed = false

    func body(content: Content) -> some View {
        content
            .focusable(ids.count > 1, interactions: .edit).focused($keyed).focusEffectDisabled()
            .onChange(of: keyed) { _, now in ringed = now && NSApp.currentEvent?.type == .keyDown }
            .overlay { if keyed, ringed { RoundedRectangle(cornerRadius: 12, style: .continuous).inset(by: -3).stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3) } }
            .onKeyPress(phases: [.down, .repeat]) { press in
                guard let next = Self.next(press.key, ids, chosen) else { return .ignored }
                ringed = true
                choose(next)
                return .handled
            }
    }
    static func next(_ key: KeyEquivalent, _ ids: [String], _ chosen: String?) -> String? {
        let down = switch key { case .downArrow, .rightArrow: 1; case .upArrow, .leftArrow: -1; default: 0 }
        guard down != 0, !ids.isEmpty else { return nil }
        guard let at = chosen.flatMap(ids.firstIndex(of:)) else { return ids.first }
        return ids[min(max(at + down, 0), ids.count - 1)]
    }
}

/// "8 More…", at the end of a list: opens the app's own panel.
private struct FirstMore: View {
    let title: String
    let open: () -> Void
    var body: some View {
        Button(title, action: open).buttonStyle(ProjectChoiceStyle()).font(.system(size: 12)).foregroundStyle(ChatInk.secondary).padding(.top, 3)
    }
}

/// One of two ways, as a card.
struct FirstCard: View {
    static let ground = ChatColumn.tone(.white, NSColor(white: 1, alpha: 0.045))
    let symbol: String, title: String, line: String
    let chosen: Bool
    var off = false
    let choose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous)
        Button(action: choose) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(ChatInk.secondary).frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    FirstLine(line)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .background(Self.ground, in: shape)
            .overlay(shape.strokeBorder(chosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ChatColumn.line), lineWidth: chosen ? 2 : 1))
            .opacity(off ? 0.6 : 1).contentShape(shape)
        }
        .buttonStyle(.plain).focusable(false).disabled(off)
        .accessibilityElement(children: .ignore).accessibilityLabel(title + ". " + line)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton).accessibilityAction { if !off { choose() } }
    }
}

// MARK: - 1: the harness and the model

private struct FirstModelStep: View {
    let state: PickerState
    private var panels: ChoicePanels { state.drafts.panels }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Harness").font(.system(size: 13.5, weight: .semibold)).accessibilityAddTraits(.isHeader)
            FirstLine("Lets the model read your files, change them and run commands.").padding(.top, 1).padding(.bottom, 7)
            harnesses
            HStack(spacing: 8) {
                Text("Model").font(.system(size: 13.5, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                engine
            }
            .padding(.top, 16).padding(.bottom, 6)
            models
        }
        .onChange(of: state.tool) { state.choseFirst() }
        .onChange(of: state.chosen?.id) { _, id in
            state.choseFirst()
            if id != nil, panels.open == nil, state.firstSteps.gone == id { state.firstSteps.gone = nil }
        }
    }

    // The harnesses

    @ViewBuilder private var harnesses: some View {
        if let found = state.stepHarnesses {
            if found.rows.isEmpty { missing } else {
                let one = found.rows.count == 1
                FirstBox {
                    ForEach(found.rows) { harness in
                        if harness.id != found.rows.first?.id { Divider() }
                        FirstRow(name: harness.name, end: state.installedVersions[harness.id] ?? "", chosen: one ? nil : harness.id == state.tool, symbol: "terminal") { state.pickHarness(harness.id) }
                    }
                }
                .modifier(FirstKeys(ids: found.rows.map(\.id), chosen: state.tool) { state.pickHarness($0) })
                .accessibilityElement(children: .contain).accessibilityLabel("Harness")
                // Its own settings may send its chats elsewhere than the engine.
                ForEach(state.tool == Harness.standard ? state.claudeOverrides : []) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        FirstLine(item.line, warns: true)
                        FirstLine(item.effect(state.engine.name))
                        ClaudeOverrideActions(state: state, item: item).controlSize(.small)
                    }
                    .padding(.top, 9).help(ClaudeOverride.why(state.engine.name))
                }
            }
            // Without any, the two that are named above are of them.
            let more = found.rows.isEmpty && unserved == nil ? found.more - 2 : found.more
            if more > 0 {
                FirstMore(title: "\(more) More…") { panels.open = .harness }
                    .help("Shows every harness, and how one is installed")
                    .panel(isPresented: panels.shows(.harness), arrowEdge: .bottom) { HarnessPanel(state: state, panels: panels) }
            }
        } else if state.absent || state.listed == nil && [.offline, .timeout, .auth, .invalid, .localOnly].contains(state.catalog.state) && !state.starting {
            FirstBox { FirstRow(name: state.harness.name, line: "More are listed once \(state.engine.name) runs.", symbol: "terminal") {} }
        } else { FirstLooking(words: "Looking…") }
    }
    /// None is here: two to begin with, each with the command that installs it.
    /// One that is here, where the person's own server speaks the way of none: another harness wouldn't help. On oMLX and Ollama one would.
    private var unserved: Harness? { state.engine.kind == .endpoint ? state.firstStepsFound?.first(where: \.installed) : nil }
    @ViewBuilder private var missing: some View {
        if let one = unserved {
            FirstBox { FirstRow(name: "None that runs on \(state.engine.name)", line: "\(one.name) is here, but can’t use it. Choose another engine below.", symbol: "terminal") {} }.help(one.unavailable)
        } else { installs }
    }
    private var installs: some View {
        FirstBox {
            ForEach([Harness.named(Harness.standard), Harness.named("opencode")]) { harness in
                if harness.id != Harness.standard { Divider() }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(harness.name)
                        FirstLine(state.firstSteps.awaited == harness.id ? "Copied. Run it in the Terminal app, and it is found here." : FirstStepsLists.needs(harness))
                    }
                    Spacer(minLength: 0)
                    if state.firstSteps.awaited == harness.id { ProgressView().controlSize(.small) }
                    Button("Copy Command") { state.copyInstall(harness) }.controlSize(.small)
                        .help("Copies “\(harness.install)”. \(appName) runs nothing itself.").accessibilityLabel("Copy the command that installs \(harness.name)")
                }
                .padding(.horizontal, 11).padding(.vertical, 7)
            }
        }
    }

    // The engine, and its models

    private var server: Requirement? { state.requirements.first { $0.kind == .server } }

    /// How the engine is, in a word. Where it takes more to say, the row under it says it.
    private var word: String? {
        guard let server else { return nil }
        if server.met { return server.text.lowercasedFirst }
        if state.starting { return "starting…" }
        switch (server.remedy, state.catalog.state) {
        case (_, .checking), (_, .loading): return "looking…"
        case (.start, _): return "not running"
        case (.download, _): return "not installed"
        default: return nil
        }
    }

    private var engine: some View {
        Menu {
            Picker("Engine", selection: Binding(get: { state.projectEngine }, set: state.pickFirst)) {
                ForEach(EngineKind.allCases, id: \.self) { Text(state.engineTitle($0)).tag($0) }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Engine Settings…") { state.openSettings(pane: .engine) }
        } label: {
            HStack(spacing: 5) {
                Circle().fill(server?.met == true ? AnyShapeStyle(Color.green) : AnyShapeStyle(ChatInk.warning)).frame(width: 7, height: 7)
                Text(state.engine.name)
                if let word { Text(word).foregroundStyle(ChatInk.secondary).lineLimit(1) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(ChatInk.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("What runs the models. Each project can use another.")
        .accessibilityLabel("Engine").accessibilityValue(state.engine.name + ", " + (server?.text ?? ""))
    }

    @ViewBuilder private var models: some View {
        if state.starting { FirstLooking(words: "\(state.engine.name) is starting. Its models are listed in a moment.") } else {
            switch state.catalog.state {
            case .checking, .loading: FirstLooking(words: "Looking for models…")
            case .ready where !state.catalog.models.isEmpty: listed
            case .ready, .empty: none
            default: down
            }
        }
    }

    @ViewBuilder private var listed: some View {
        let found = state.stepModels, one = found.rows.count == 1, catalog = state.catalog, chosen = state.chosen.flatMap { $0.blocked ? nil : $0 }
        if let gone = state.firstSteps.gone { FirstLine("\(gone) isn’t on \(state.engine.name) any more.", warns: true).padding(.bottom, 6) }
        FirstBox {
            ForEach(found.rows) { model in
                if model.id != found.rows.first?.id { Divider() }
                FirstRow(name: model.id, line: FirstStepsLists.meaning(model), warns: model.cloud, end: model.cloud ? "" : model.memory.map(Catalog.bytes) ?? "", under: model.limit.map(Catalog.size) ?? "",
                         chosen: one ? nil : model.id == chosen?.id, refusal: FirstStepsLists.reason(model, in: catalog, for: state.harness), symbol: "cube") { pick(model.id) }
            }
        }
        .modifier(FirstKeys(ids: found.rows.filter { FirstStepsLists.reason($0, in: catalog, for: state.harness) == nil }.map(\.id), chosen: chosen?.id, choose: pick))
        .accessibilityElement(children: .contain).accessibilityLabel("Model")
        if found.more > 0 {
            FirstMore(title: "All \(found.rows.count + found.more) Models…") { panels.open = .model }
                .help("Shows the models of every engine, with a search")
                .panel(isPresented: panels.shows(.model), arrowEdge: .bottom) { ModelPanel(state: state, chat: nil, conversation: nil, panels: panels) }
        }
        if chosen == nil, FirstStepsLists.own(catalog) == nil { unsuited } else if let chosen, !chosen.cloud, let ceiling = catalog.ceiling, let size = chosen.footprint ?? chosen.size, ceiling > 0 {
            HStack(spacing: 9) {
                Capsule().fill(.primary.opacity(0.13)).frame(height: 5)
                    .overlay(alignment: .leading) {
                        GeometryReader { bar in Capsule().fill(chosen.loaded ? AnyShapeStyle(Color.green) : AnyShapeStyle(.primary.opacity(0.35))).frame(width: bar.size.width * min(1, CGFloat(size) / CGFloat(ceiling))) }
                    }
                Text(Catalog.share(size, of: ceiling) + " for models").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary).fixedSize()
            }
            .padding(.top, 9)
            .help("What \(chosen.id) takes of the memory that \(state.engine.name) gives models")
            .accessibilityElement(children: .ignore).accessibilityLabel("Memory for models").accessibilityValue(Catalog.share(size, of: ceiling))
        }
        // The two figures of a row, for who meets them here for the first time.
        if found.rows.contains(where: { !$0.cloud && $0.limit != nil }) { FirstLine("At the right a model’s size and its context, which is how much text it keeps in mind at once.").padding(.top, 8) }
    }
    private func pick(_ id: String) {
        state.firstSteps.gone = nil
        state.pickModel(id)
    }
    /// All are too small for the harness or too large for the Mac.
    @ViewBuilder private var unsuited: some View {
        let other = state.firstOther
        FirstLine("None of these suits \(state.harness.name) on this Mac." + (other.map { " \($0.name) is here too and takes a shorter context." } ?? "")).padding(.top, 9).padding(.bottom, 7)
        HStack(spacing: 8) {
            if let other { Button("Use \(other.name)") { state.pickHarness(other.id) }.buttonStyle(.borderedProminent) }
            ModelSourceButton(engine: state.engine)
        }
        .controlSize(.small)
    }

    /// The engine runs and has no model yet.
    @ViewBuilder private var none: some View {
        if let said = state.firstModel {
            FirstBox { row(said.title.keptGB, said.detail.keptGB) { if said.model != nil { Button("Get It…") { state.getFirstModel() }.buttonStyle(.borderedProminent).accessibilityLabel(said.spoken) } } }
        } else {
            let need = FirstModel.lines(state.catalog.need)
            FirstBox { row(need.first.isEmpty ? "No model yet." : need.first, need.second) { ModelSourceButton(engine: state.engine) } }
        }
    }
    /// The engine doesn't answer, or isn't there.
    @ViewBuilder private var down: some View {
        if let server, server.remedy == .download {
            if state.lacksOnlyOMLX {
                FirstBox { row("oMLX is not installed. Ollama is.", "Either runs the models on this Mac.") { Button("Use Ollama") { state.pickFirst(.ollama) }.buttonStyle(.borderedProminent) } }
            } else {
                FirstLine("An engine runs the models on this Mac, and there is none yet. Either will do. Once it is there, this goes on by itself.").padding(.bottom, 7)
                FirstBox {
                    row("oMLX", "Made for Apple silicon.") { Link("Get oMLX", destination: state.engines(.omlx, state.store).source).buttonStyle(.borderedProminent) }
                    Divider()
                    row("Ollama", "Models in its app, or by a command.") { Link("Get Ollama", destination: state.engines(.ollama, state.store).source).buttonStyle(.bordered) }
                }
                FirstMore(title: "I Have a Server of My Own…") {
                    state.firstSteps.awaitsServer = true
                    state.openSettings(pane: .engine)
                }.help("Opens Settings › Engine, where its address goes")
            }
        } else if let server {
            FirstBox {
                row(server.remedy == .start ? "Its models are listed once it runs." : server.text, "") {
                    switch server.remedy {
                    case .start: Button("Start \(state.engine.name)") { state.startServer() }.buttonStyle(.borderedProminent)
                    case .configure: Button("Settings…") { state.openSettings(pane: .engine) }.help("Opens Settings › Engine, where the endpoint's address and key are")
                    default: Button("Reload") { state.perform(.reload) }
                    }
                }
            }
        }
    }
    private func row(_ title: String, _ line: String, @ViewBuilder _ button: () -> some View) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if !line.isEmpty { FirstLine(line) }
            }
            Spacer(minLength: 0)
            button().controlSize(.small).fixedSize()
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
    }
}

private struct FirstLooking: View {
    let words: String
    var body: some View {
        FirstBox {
            HStack(spacing: 9) { ProgressView().controlSize(.small); Text(words).fixedSize(horizontal: false, vertical: true) }.padding(.horizontal, 11).padding(.vertical, 8)
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: - 2: chat or terminal

private struct FirstPlaceStep: View {
    let state: PickerState

    var body: some View {
        let viewed = ChatSurface.begins(state.tool), place = state.firstPlace
        VStack(alignment: .leading, spacing: 9) {
            Text(viewed ? "The same harness, in two ways. You can switch in any chat with ⌘J." : "\(state.harness.name) has only its own screen.").fixedSize(horizontal: false, vertical: true).padding(.bottom, 5)
            VStack(spacing: 9) {
                FirstCard(symbol: "bubble.left", title: "Chat", line: viewed ? "Replies, files and questions, easy to read." : "\(state.harness.name) has no Chat view.",
                          chosen: place == .chat, off: !viewed) { state.setNewChats(.chat) }
                FirstCard(symbol: "terminal", title: "Terminal", line: "The harness’s own screen, as in the Terminal app.", chosen: place == .terminal) { if viewed { state.setNewChats(.terminal) } }
            }
            .modifier(FirstKeys(ids: viewed ? ["chat", "terminal"] : [], chosen: place.rawValue) { if let next = ChatSurface(rawValue: $0) { state.setNewChats(next) } })
            if viewed { FirstLine("Hold ⌥ as you start a chat, and it begins in the other one.").padding(.top, 4) }
        }
    }
}

// MARK: - 3: how it looks

private struct FirstLookStep: View {
    let state: PickerState
    private var appearance: some View {
        Picker("Appearance", selection: Binding(get: { state.appearance }, set: state.setAppearance)) {
            ForEach(Appearance.allCases, id: \.self) { Text($0.name).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
    static let acts: [(scene: AsterScene, word: String)] = [(.thinks, "thinks"), (.reads, "reads"), (.edits, "edits"), (.runs, "runs a command"), (.browses, "browses"), (.asks, "asks you"), (.done, "is done")]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("You see it on the right. All of it is in Settings too.").fixedSize(horizontal: false, vertical: true).padding(.bottom, 13)
            FirstBox {
                ForEach(ChatReading.allCases, id: \.self) { reading in
                    if reading != ChatReading.allCases.first { Divider() }
                    FirstRow(name: reading.name, line: reading.line, chosen: state.reading == reading) { state.setReading(reading) }
                }
            }
            .modifier(FirstKeys(ids: ChatReading.allCases.map(\.rawValue), chosen: state.reading.rawValue) { if let next = ChatReading(rawValue: $0) { state.setReading(next) } })
            .accessibilityElement(children: .contain).accessibilityLabel("Reading")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { Text("Appearance").fixedSize(); Spacer(minLength: 0); appearance }
                VStack(alignment: .leading, spacing: 6) { Text("Appearance"); appearance }
            }
            .padding(.top, 15)
            Divider().padding(.vertical, 13)
            HStack {
                Text("Aster")
                Spacer(minLength: 8)
                Toggle("Aster", isOn: Binding(get: { state.aster }, set: state.setAster)).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            FirstLine("The star over the field. It shows what a chat is doing. Try it.").padding(.trailing, 40).padding(.top, 1).padding(.bottom, 9)
            FirstFlow(spacing: 6) {
                ForEach(Self.acts, id: \.word) { act in
                    let on = state.firstSteps.acts == act.scene
                    Button(act.word) { state.firstSteps.acts = act.scene }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.secondary))
                        .padding(.horizontal, 9).frame(height: 23)
                        .background { if on { Capsule(style: .circular).fill(.primary.opacity(0.13)) } else { Capsule(style: .circular).strokeBorder(.primary.opacity(0.18)) } }
                        .contentShape(Capsule()).accessibilityLabel("Aster \(act.word)").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .disabled(!state.aster).opacity(state.aster ? 1 : 0.45)
        }
    }
}

/// Small buttons in lines, as many in one as it has room for.
struct FirstFlow: Layout {
    var spacing: CGFloat
    private func lines(_ width: CGFloat, _ views: Subviews) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, wide: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, tall) = (0, y + tall + spacing, 0) }
            places.append(CGPoint(x: x, y: y))
            (x, tall, wide) = (x + size.width + spacing, max(tall, size.height), max(wide, x + size.width))
        }
        return (places, CGSize(width: wide, height: y + tall))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { lines(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, lines(bounds.width, subviews).places) { view.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: .unspecified) }
    }
}

// MARK: - 4: what may go online

struct FirstNetworkStep: View {
    let state: PickerState

    var body: some View {
        let blocked = state.network.newChat.blocked, outside = state.firstOutside, name = state.harness.name
        // One program of the harness's own runs the tools of all its chats: no site can be told apart there.
        let single = !NetworkGateway.harnesses.contains(state.tool)
        let untold = NetworkWords.untold(project: state.networks.reading, locked: state.networks.locked)
        VStack(alignment: .leading, spacing: 0) {
            Text(outside.map(FirstNetworkStep.sentence) ?? state.firstElsewhere ?? "The model runs on this Mac. A harness and its tools can still use the internet.").fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
            FirstBox {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                    Text("Block Internet in New Chats").fontWeight(.semibold).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    Toggle("Block Internet in New Chats", isOn: Binding(get: { blocked }, set: state.setFirstBlock)).toggleStyle(.switch).controlSize(.small).labelsHidden()
                        // Where it can't hold it can only be switched off.
                        .disabled(outside != nil && !blocked)
                    }
                    FirstLine("New chats reach only this Mac and the model on it." + (single ? " You can allow single sites, for a project or for a chat." : ""))
                }
                .padding(.horizontal, 13).padding(.vertical, 11)
            }
            VStack(alignment: .leading, spacing: 7) {
                if outside != nil {
                    FirstLine("With this on, the chats you chose don’t start.", warns: true)
                } else if let untold { FirstLine(untold, warns: true) } else if blocked, state.chatPlace == .terminal {
                    FirstLine("Chats open in the Terminal app, which can’t be blocked. No new chat starts while this is on.", warns: true)
                } else {
                    FirstLine("Installing packages, web pages and web search then don’t work" + (single ? " until you allow them." : "."))
                    if !single { FirstLine(NetworkWords.gateway(name)) }
                }
                if outside == nil, let gap = NetworkBlock.gaps[state.tool] { FirstLine(gap) }
            }
            .padding(.top, 9).padding(.horizontal, 2)
            Divider().padding(.vertical, 13)
            VStack(alignment: .leading, spacing: 7) {
                FirstLine("Each chat’s Network page shows what it reached.")
                if Fence.availability(state.tool).offered { FirstLine("Under the field of each project you can keep its chats to their folder as well.") }
            }
            .padding(.horizontal, 2)
        }
    }
    /// What can't be kept on this Mac, or off the internet.
    static func sentence(_ outside: PickerState.FirstOutside) -> String {
        switch outside {
        case .harness(let name): "\(name) can’t be kept off the internet."
        case .model(let name, let host): "\(name) runs at \(host): what you write goes there."
        }
    }
}

// MARK: - 5: where to begin

struct FirstBeginStep: View {
    let state: PickerState

    /// What a first chat still lacks. Nil where it can begin.
    static func lacks(_ state: PickerState) -> String? {
        let needs = state.requirements, engine = state.engine.name
        if let server = needs.first(where: { $0.kind == .server }), !server.met { return server.remedy == .download ? "There is no engine yet." : server.remedy == .start ? "\(engine) doesn’t run yet." : server.text + (server.text.hasSuffix(".") ? "" : ".") }
        if let found = state.firstStepsFound, !found.contains(where: \.usable) { return found.contains(where: \.installed) ? "No harness on this Mac can run on \(engine)." : "There is no harness yet." }
        if !state.harness.unavailable.isEmpty { return "\(state.harness.name) can’t run on \(engine)." }
        if state.catalog.state == .empty { return "There is no model yet." }
        return state.chosen.map { $0.blocked || !state.catalog.fits($0) } ?? true ? "No model suits \(state.harness.name) yet." : nil
    }
    /// What keeps these chats from starting, although nothing is missing.
    static func held(_ state: PickerState) -> String? {
        guard state.network.newChat.blocked, let outside = state.firstOutside else { return nil }
        let what = switch outside { case .harness(let name): "of \(name)"; case .model(let name, _): "with \(name)" }
        return "With Block Internet on no chat \(what) starts. Back leads to its switch."
    }
    /// Where what is written goes, true for what was chosen.
    static func honest(_ state: PickerState) -> (words: String, warns: Bool) {
        if state.firstOutside == nil, let elsewhere = state.firstElsewhere { return (elsewhere, true) }
        return switch state.firstOutside {
        case .model(let name, let host)?: ("\(name) runs at \(host): what you write goes there.", true)
        case .harness(let name)?: ("What you write goes to the model on this Mac. \(name) can’t be kept off the internet: each chat’s Network page shows what it reached.", false)
        case nil: (lacks(state) == nil ? "What you write goes to the model on this Mac." : "What you write goes to the model you choose.", false)
        }
    }

    var body: some View {
        let lacks = Self.lacks(state), held = Self.held(state), honest = Self.honest(state), begins = state.firstSteps.begins
        VStack(alignment: .leading, spacing: 0) {
            Text("You can do the other one at any time.").fixedSize(horizontal: false, vertical: true).padding(.bottom, 13)
            VStack(spacing: 9) {
                FirstCard(symbol: "bubble.left", title: "Without a project", line: lacks.map { $0 + " The window says what helps, and you can write there already." } ?? "For any question. The chat works in a folder that \(appName) keeps, and stands under Chats in the sidebar.",
                          chosen: begins == .chat) { state.firstSteps.begins = .chat }
                FirstCard(symbol: "folder", title: "In a folder of yours", line: "The folder becomes a project: an agent reads and changes its files, and its chats stand under its name.",
                          chosen: begins == .folder) { state.firstSteps.begins = .folder }
            }
            .modifier(FirstKeys(ids: ["chat", "folder"], chosen: begins == .chat ? "chat" : "folder") { state.firstSteps.begins = $0 == "chat" ? .chat : .folder })
            VStack(alignment: .leading, spacing: 7) {
                // The view and the folder are two things: neither of the cards is the one or the other.
                if lacks == nil, held == nil, ChatSurface.begins(state.tool) { FirstLine("Both run on the harness and model you chose, and can be seen as Chat or Terminal.") }
                if let held { FirstLine(held, warns: true) }
                FirstLine(honest.words, warns: honest.warns)
            }
            .padding(.horizontal, 2).padding(.top, 12)
            Divider().padding(.vertical, 13)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check for Updates Automatically")
                    FirstLine("Once a day, asks GitHub if a newer \(appName) is out.")
                }
                Spacer(minLength: 0)
                Toggle("Check for Updates Automatically", isOn: Binding(get: { state.updates.automatic }, set: state.setAutomaticUpdates)).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            .help("The request names the repository and \(appName)'s version, and nothing else. Nothing is installed until you choose Install and Relaunch.")
        }
    }
}

// MARK: - What is left of them

/// In the sidebar, over Open Folder…, while the steps were left half way.
struct FirstStepsCard: View {
    let state: PickerState
    let step: FirstStep

    var body: some View {
        let place = state.firstStepsPlace(step)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("First Steps").fontWeight(.medium)
                Spacer(minLength: 0)
                Button { state.forgetFirstSteps() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(ChatInk.secondary).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Puts this away. Help › First Steps… opens them again.").accessibilityLabel("Put First Steps away")
            }
            // Not of a fixed height: asked for its least, the window would be as tall as this is with a letter in each line.
            Text("Next: \(step.next). \(place.left) of \(place.of) left.").font(.callout).foregroundStyle(ChatInk.secondary).lineLimit(2)
            HStack(spacing: 10) {
                FirstBars(at: 0, done: place.at - 1, of: place.of)
                Button("Go On") { state.resumeFirstSteps() }.controlSize(.small).disabled(!state.opensFirstSteps)
            }
            .padding(.top, 4)
        }
        .padding(.leading, 11).padding(.trailing, 9).padding(.vertical, 9)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 2)
        .accessibilityElement(children: .contain).accessibilityLabel("First Steps")
    }
}
extension FirstBars {
    /// For the card: those that are done, and none that is open.
    init(at: Int, done: Int, of: Int) { self.init(at: at == 0 ? done + 1 : at, of: of, opens: at != 0) }
}
