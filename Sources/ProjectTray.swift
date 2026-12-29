import SwiftUI

// The tray under the field of a project's page. The field stands on it, and what shows of it below says in words what the
// project's next chats are given (ProjectSettings.swift), so that nobody has to open anything to see it, and at its end where
// the chat works (ProjectPlace.swift). What has two or three answers is chosen in a popover and counts at once; what is written
// has its window.

/// The field on its tray.
struct ProjectTray<Field: View>: View {
    let state: PickerState
    /// How wide it is, by the page's width: what it measured of itself came late now and then, or was that of a layout before.
    let width: CGFloat
    /// The popover that is open.
    @Binding var open: ProjectSetting.Kind?
    /// Opens a setting's window.
    let show: (ProjectSetting.Kind) -> Void
    /// For the pictures of what a real check or harness would have to say first.
    var given: [ProjectSetting]?
    @ViewBuilder let field: Field

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ChatRadius.composer, style: .continuous)
        VStack(spacing: 0) {
            // Over the places: its lists hang down over them.
            field.zIndex(1)
            ProjectTrayLine(state: state, width: width, open: $open, show: show, given: given)
        }
        .background { shape.fill(ChatColumn.inset).overlay(shape.strokeBorder(ChatLift.edge, lineWidth: 0.5)) }
    }
}

/// How the places have room beside each other. What a chat can reach always has its words; the other three give theirs up in a
/// narrow window, and before one of the first two were cut there is a second row.
struct ProjectTrayRoom: Equatable {
    /// `short`: the launch options say less. `shorter`: the instructions too.
    enum Words: Equatable { case whole, short, shorter, none }
    var words = Words.whole
    /// The place of the chat without the name of a branch that is to be made.
    var named = true
    var rows = 1

    static let sign: CGFloat = 14, gap: CGFloat = 5, edge: CGFloat = 6, tall: CGFloat = 24
    /// Between two places, between the two rows, and around it all. One row and what is around it are 35 points.
    static let between: CGFloat = 3, apart: CGFloat = 3, side: CGFloat = 9, above: CGFloat = 5.5
    /// The line between what a chat can reach and what it works with.
    static let line: CGFloat = 5
    /// A long command keeps its end, which says how it went.
    static let widest: CGFloat = 190

    /// A place without its words.
    static let around = sign + gap + edge * 2
    static let bare = sign + edge * 2
    static func wide(_ words: String) -> CGFloat { ceil((words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: ProjectLineType.size)]).width) }

    /// What a place says in this room. Nil: its sign alone.
    func text(_ row: ProjectSetting) -> String? {
        if Self.reach.contains(row.kind) { return row.text }
        return switch words { case .whole: row.text; case .short: row.kind == .options ? row.short ?? row.text : row.text; case .shorter: row.short ?? row.text; case .none: nil }
    }
    /// These are never cut, and never a sign alone.
    static let reach: Set<ProjectSetting.Kind> = [.fence, .network]
    func width(_ row: ProjectSetting) -> CGFloat {
        guard let text = text(row) else { return Self.bare }
        return Self.around + (Self.reach.contains(row.kind) ? Self.wide(text) : min(Self.wide(text), Self.widest))
    }

    /// `end`: how wide what stands at the right end is, with the name of the branch to come and without. Zero: nothing does.
    static func of(_ width: CGFloat, _ settings: [ProjectSetting], end: (named: CGFloat, short: CGFloat)) -> ProjectTrayRoom {
        let width = width - side * 2, last = end.named > 0 ? [end] : []
        let steps = [ProjectTrayRoom(), .init(words: .short), .init(words: .shorter), .init(words: .short, named: false), .init(words: .shorter, named: false), .init(words: .none), .init(words: .none, named: false),
                     .init(words: .shorter, rows: 2), .init(words: .shorter, named: false, rows: 2), .init(words: .none, rows: 2), .init(words: .none, named: false, rows: 2)]
        return steps.first { step in
            func needs(_ rows: [ProjectSetting], line: Bool, ends: Bool) -> CGFloat {
                let parts = rows.map(step.width) + (line ? [Self.line] : []) + (ends ? last.map { step.named ? $0.named : $0.short } : [])
                return parts.reduce(0, +) + between * CGFloat(max(0, parts.count - 1))
            }
            let first = settings.filter { reach.contains($0.kind) }, rest = settings.filter { !reach.contains($0.kind) }
            return step.rows == 1 ? needs(settings, line: first.count > 1, ends: true) <= width : max(needs(first, line: false, ends: false), needs(rest, line: false, ends: true)) <= width
        } ?? steps[steps.count - 1]
    }
}

/// Lays the places out in one row or in two. A place stays the same one when its row changes, and an open popover with it.
struct ProjectTrayRows: Layout {
    /// How many stand in the first row, where there are two.
    var first: Int?
    /// The last one stands at the right end.
    var ends: Bool

    private func rows(_ views: Subviews) -> [Range<Int>] { first.map { [0 ..< min($0, views.count), min($0, views.count) ..< views.count] } ?? [0 ..< views.count] }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews), sizes = subviews.map { $0.sizeThatFits(.unspecified).width }
        let widest = rows.map { row in sizes[row].reduce(0, +) + ProjectTrayRoom.between * CGFloat(max(0, row.count - 1)) }.max() ?? 0
        return CGSize(width: proposal.width.map { $0.isFinite ? $0 : widest } ?? widest, height: ProjectTrayRoom.tall * CGFloat(rows.count) + ProjectTrayRoom.apart * CGFloat(rows.count - 1))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (row, range) in rows(subviews).enumerated() {
            let y = bounds.minY + ProjectTrayRoom.tall / 2 + CGFloat(row) * (ProjectTrayRoom.tall + ProjectTrayRoom.apart)
            var x = bounds.minX
            for index in range {
                let size = subviews[index].sizeThatFits(.unspecified), last = ends && index == subviews.count - 1
                subviews[index].place(at: CGPoint(x: last ? max(x, bounds.maxX - size.width) : x, y: y), anchor: .leading, proposal: ProposedViewSize(size))
                x += size.width + ProjectTrayRoom.between
            }
        }
    }
}

/// The places themselves.
struct ProjectTrayLine: View {
    let state: PickerState
    let width: CGFloat
    @Binding var open: ProjectSetting.Kind?
    let show: (ProjectSetting.Kind) -> Void
    var given: [ProjectSetting]?

    var body: some View {
        let loose = LooseChats.is(state.path), settings = (given ?? ProjectSetting.all(state)).filter { !loose || $0.kind != .network || Self.tells($0) || open == .network }
        let repository = loose ? nil : state.repository
        let end = repository.map { (ProjectPlaceMenu.said(state, $0).width, ProjectPlaceMenu.said(state, $0, short: true).width) } ?? (loose && !state.unmade ? (Self.finder, Self.finder) : (0, 0))
        let room = ProjectTrayRoom.of(width, settings, end: end)
        let first = settings.filter { ProjectTrayRoom.reach.contains($0.kind) }, rest = settings.filter { !ProjectTrayRoom.reach.contains($0.kind) }
        ProjectTrayRows(first: room.rows == 1 ? nil : first.count, ends: end.0 > 0) {
            ForEach(first) { place($0, room) }
            if room.rows == 1, first.count > 1 { Rectangle().fill(ChatColumn.line).frame(width: 1, height: 13).padding(.horizontal, 2).accessibilityHidden(true) }
            ForEach(rest) { place($0, room) }
            if let repository { ProjectPlaceMenu(state: state, repository: repository, short: !room.named) }
            // What these chats write is in a folder of the app's that nobody would look for. It is there from the first chat on.
            if loose, !state.unmade { finder }
        }
        .padding(.horizontal, ProjectTrayRoom.side).padding(.vertical, ProjectTrayRoom.above)
    }

    /// On the page of the chats without a project the network is there while it is not as anybody would think: blocked, or a site of it.
    /// It stays while its popover is open, whatever is switched there.
    static func tells(_ network: ProjectSetting) -> Bool { network.set || network.note != nil }

    static let inFinder = "Show in Finder"
    private static var finder: CGFloat { ProjectTrayRoom.wide(inFinder) + ProjectTrayRoom.edge * 2 }
    private var finder: some View {
        Button { state.revealLoose() } label: {
            Text(Self.inFinder).font(.system(size: ProjectLineType.size)).foregroundStyle(ChatInk.secondary).padding(.horizontal, ProjectTrayRoom.edge).frame(height: ProjectTrayRoom.tall).contentShape(Rectangle())
        }
        .buttonStyle(ProjectChoiceStyle()).fixedSize().help(shortened(LooseChats.folder))
    }

    private func place(_ row: ProjectSetting, _ room: ProjectTrayRoom) -> some View {
        // A check that ran after a chat's turn has the way there too. The others have their window alone.
        let ran = row.kind == .check ? state.checkWord.flatMap { word in state.checked(word).map { (word: word, chat: $0) } } : nil
        let pops = ProjectTrayRoom.reach.contains(row.kind) || ran != nil
        return Button { if pops { open = open == row.kind ? nil : row.kind } else { show(row.kind) } } label: { ProjectTrayLabel(row: row, text: room.text(row), open: open == row.kind) }
            .buttonStyle(ProjectChoiceStyle()).fixedSize()
            .panel(isPresented: Binding { pops && open == row.kind } set: { if !$0, open == row.kind { open = nil } }, arrowEdge: .bottom) {
                switch row.kind {
                case .fence: ProjectFolderPanel(state: state, path: state.path, more: { show(.fence) }, close: { open = nil })
                case .network: ProjectNetworkPanel(state: state, path: state.path, more: { show(.network) })
                default: if let ran { ProjectCheckPanel(word: ran.word, chat: ran.chat, go: { open = nil; state.show(ran.chat, focus: true) }, more: { show(.check) }) }
                }
            }
            // A result that a changed file takes away closes its popover, and the next one doesn't open it by itself.
            .onChange(of: pops) { if !pops, open == row.kind { open = nil } }
            .help(row.tip).accessibilityLabel(row.title).accessibilityValue(row.value)
    }
}

/// A sign and what is so. Off is quiet, what is set is in the page's ink, and only what doesn't hold or failed is orange.
struct ProjectTrayLabel: View {
    let row: ProjectSetting
    /// Nil: the sign alone.
    let text: String?
    var open = false

    var body: some View {
        HStack(spacing: ProjectTrayRoom.gap) {
            sign.frame(width: ProjectTrayRoom.sign)
            if let text {
                if ProjectTrayRoom.reach.contains(row.kind) { Text(text).fixedSize() } else { Text(text).lineLimit(1).truncationMode(.head).frame(maxWidth: ProjectTrayRoom.widest).fixedSize() }
            }
        }
        .font(.system(size: ProjectLineType.size))
        .foregroundStyle(row.warns ? AnyShapeStyle(ChatInk.warning) : row.set ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.secondary))
        .padding(.horizontal, ProjectTrayRoom.edge).frame(height: ProjectTrayRoom.tall)
        .background(open ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        .contentShape(Rectangle())
    }
    @ViewBuilder private var sign: some View {
        switch row.sign {
        case .running: ProgressView().controlSize(.mini)
        case .passed: Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.green)
        case .failed: Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold))
        // Alone it has to say which place it is, and its colour says the rest.
        case nil: Image(systemName: row.warns && text != nil ? "exclamationmark.triangle.fill" : row.symbol).imageScale(.small)
        }
    }
}

// MARK: The popovers

/// What the popovers share: what they are for, what doesn't hold, and the way to the window with the rest.
@MainActor enum ProjectPanelLook {
    static func head(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(line).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 6)
    }
    /// In orange what doesn't hold, and quietly why something can't be had.
    static func note(_ words: String, warns: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: warns ? "exclamationmark.triangle.fill" : "info.circle").accessibilityHidden(true)
            Text(words).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5)).foregroundStyle(warns ? ChatInk.warning : ChatInk.secondary).padding(.horizontal, 14).padding(.bottom, 7)
        .accessibilityElement(children: .combine)
    }
    static func name(_ path: String) -> String { URL(fileURLWithPath: ProjectInstructions.owner(path)).lastPathComponent }
}

/// The last line of a popover.
struct ProjectPanelFoot: View {
    let title: String
    var note = ""
    let act: () -> Void
    @State private var over = false

    var body: some View {
        VStack(spacing: 0) {
            ChoiceLook.line
            Button(action: act) {
                HStack(spacing: 0) {
                    Text(title).fixedSize()
                    Spacer(minLength: 10)
                    if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(ChatInk.secondary) }
                }
                .font(.system(size: 13)).lineLimit(1).padding(.horizontal, 8).frame(height: 26)
                .background(over ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(ProjectRowStyle()).onHover { over = $0 }.padding(6)
        }
    }
}

/// Keep to This Folder: its three choices, in force at once. The folders also allowed and what works differently are in the sheet.
struct ProjectFolderPanel: View {
    let state: PickerState
    let path: String
    let more: () -> Void
    let close: () -> Void
    static let width: CGFloat = 384, foot = "Also Allowed and What Works Differently…"

    var body: some View {
        let loose = LooseChats.is(path), setting = state.fence(for: path), home = Fence.holdsHome(path), can = Fence.availability(state.tool), choice: Fence.Setting.Choice = home ? .off : setting.choice
        VStack(alignment: .leading, spacing: 0) {
            ProjectPanelLook.head("Keep to This Folder", loose ? "For chats without a project, from their next start" : "For chats in \(URL(fileURLWithPath: path).lastPathComponent), from their next start")
            if let why = Self.why(home: home, can: can, setting: setting, name: state.harness.name, terminal: state.chatPlace == .terminal, byBlock: ProjectSetting.byBlock(state, path), loose: loose) { ProjectPanelLook.note(why.words, warns: why.warns) }
            VStack(spacing: 0) {
                row(.off, choice, "Files anywhere", "Chats can read and change whatever you can")
                row(.keep, choice, ProjectSetting.only(loose), "They change files only \(loose ? "in the folder that \(appName) keeps for them" : "here") and in temporary folders, and can’t read your keys or your \(loose ? "projects" : "other projects")", off: home || !can.offered)
                row(.keepUnasked, choice, ProjectSetting.only(loose) + ", and don’t ask", "Edits and commands run without asking, as they can’t leave the folder. In the Chat view only", off: home || !can.offered)
            }
            .padding(.horizontal, 6).padding(.bottom, 6)
            // Where it can't be, there is nothing more to choose.
            if !home, can.offered { ProjectPanelFoot(title: Self.foot, note: setting.on ? Self.also(setting.also.count) : "", act: more) }
        }
        .frame(width: Self.width).background(PanelKeys())
    }

    /// The choices that can be had here, for the arrow keys.
    static func free(_ state: PickerState, _ path: String) -> [Fence.Setting.Choice] { Fence.holdsHome(path) || !Fence.availability(state.tool).offered ? [.off] : [.off, .keep, .keepUnasked] }
    static func chosen(_ state: PickerState, _ path: String) -> Fence.Setting.Choice { Fence.holdsHome(path) ? .off : state.fence(for: path).choice }
    static func spot(_ choice: Fence.Setting.Choice) -> ChoiceSpot { ChoiceSpot(area: .folder, id: "\(choice)") }
    /// The folders that were also allowed stay, for when it is kept again: in the sheet one sees them go, and here one doesn't.
    static func choose(_ value: Fence.Setting.Choice, _ state: PickerState, _ path: String) {
        if value != chosen(state, path) { state.setFence(path, Fence.Setting(value, also: state.fence(for: path).also)) }
    }

    /// What doesn't hold, or why it can't be.
    static func why(home: Bool, can: Fence.Availability, setting: Fence.Setting, name: String, terminal: Bool, byBlock: Bool = false, loose: Bool = false) -> (words: String, warns: Bool)? {
        if home { return ("This folder holds your home folder, so there is nothing to keep the chat out of.", true) }
        let row = ProjectSetting.fence(name: name, availability: can, setting: setting, terminal: terminal, byBlock: byBlock, loose: loose)
        return (can.offered ? row.note : row.tip).map { ($0, row.warns) }
    }
    static func also(_ count: Int) -> String { count == 0 ? "No other folder" : count == 1 ? "1 other folder" : "\(count) other folders" }

    private func row(_ value: Fence.Setting.Choice, _ chosen: Fence.Setting.Choice, _ title: String, _ line: String, off: Bool = false) -> some View {
        ProjectFolderRow(title: title, line: line, chosen: value == chosen, off: off, marked: state.drafts.panels.spot == Self.spot(value)) {
            Self.choose(value, state, path)
            close()
        }
    }
}

private struct ProjectFolderRow: View {
    let title: String, line: String
    let chosen: Bool, off: Bool
    /// The arrow keys are here.
    var marked = false
    let pick: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: chosen ? "largecircle.fill.circle" : "circle").foregroundStyle(chosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ChatInk.secondary)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(line).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13)).padding(.horizontal, 8).padding(.vertical, 6)
            .background(over && !off || marked ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
            .overlay { if marked { RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(ProjectRowStyle()).focusable(false).disabled(off).opacity(off ? 0.45 : 1)
        .onHover { over = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Behind a check that ran: how it went, the chat after whose turn it ran, and the way to the check's own window.
struct ProjectCheckPanel: View {
    let word: ProjectCheckWord
    let chat: OpenChat
    let go: () -> Void, more: () -> Void
    static let width: CGFloat = 300, show = "Show the Chat It Ran In", foot = "Change the Check…"
    @State private var over = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProjectPanelLook.head(CheckSheet.title, word.text)
            Button(action: go) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.show).font(.system(size: 13))
                    Text(SidebarWords.title(chat)).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.tail)
                }
                .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
                .background(over ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(ProjectRowStyle()).onHover { over = $0 }.padding(.horizontal, 6).padding(.bottom, 6)
            ProjectPanelFoot(title: Self.foot, act: more)
        }
        .frame(width: Self.width).background(PanelKeys())
    }
}

/// Network: the project's switches and its sites, in force at once. Sites are added, changed and removed in the sheet, where one also
/// says what becomes of a list that may be another program's.
struct ProjectNetworkPanel: View {
    let state: PickerState
    let path: String
    let more: () -> Void
    static let width: CGFloat = 352, foot = "Add or Change Sites…", doubted = "Look at the List…"
    /// So many sites stand there whole. More scroll, and half of the next one shows that they do.
    static let most = 5, tall: CGFloat = 272

    var body: some View {
        let row = ProjectSetting.all(state).first { $0.kind == .network }, known = state.networks.of(path)
        VStack(alignment: .leading, spacing: 0) {
            ProjectPanelLook.head("Network", LooseChats.is(path) ? "For new chats without a project" : "For new chats in \(ProjectPanelLook.name(path))")
            if let row, let note = row.note { ProjectPanelLook.note(ProjectSetting.sentences([note, known.doubted ? "Until you decide, only what it blocks counts." : nil]), warns: row.warns) }
            ProjectSwitches(state: state, path: path, flat: true).disabled(known.doubted)
            if state.stands(project: path).count > Self.most {
                ScrollView { sites }.frame(height: Self.tall).disabled(known.doubted)
            } else { sites.disabled(known.doubted) }
            ProjectPanelFoot(title: known.doubted ? Self.doubted : Self.foot, act: more)
        }
        .frame(width: Self.width).background(PanelKeys())
    }
    private var sites: some View { ProjectSites(state: state, path: path, flat: true).padding(.top, 6).padding(.bottom, 8) }
}
