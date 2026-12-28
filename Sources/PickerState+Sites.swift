import Foundation

// Your Sites in the window: what a project gives its new chats, and what the person says of one chat or of the project.
extension PickerState {
    /// What a new chat in a folder starts with: as its project says, and the rest as Settings does.
    func newSwitches(in folder: String) -> NetSwitches {
        let project = networks.of(folder).network
        var made = usualSwitches(in: folder)
        made.rules = NetRules(sites: project.off, lan: made.blocked && project.lan == true ? true : nil)
        return made
    }
    /// The same without the project's sites and local network, for a chat that is there already: it keeps what it has.
    func usualSwitches(in folder: String) -> NetSwitches {
        let project = networks.of(folder).network
        return NetSwitches(blocked: project.blocked ?? network.newChat.blocked, quiet: project.quiet ?? network.newChat.quiet)
    }

    /// Whether a new chat in a folder is blocked for want of an answer alone: the Keychain can't say how the person has new chats
    /// begin, and the project says nothing of it.
    func newChatsUntold(in folder: String) -> Bool { network.newChatsUntold && networks.of(folder).network.blocked == nil }
    /// A new chat gets its project's list, and where it is blocked for want of an answer its page says so. That is not the
    /// person's word on the chat, and isn't written down as one. `heir`: it goes on for a chat that they had blocked (`blocked(_:)`),
    /// which is their word on this one as well.
    func beginsNew(_ chat: OpenChat, in folder: String, heir: Bool = false) {
        network.give(chat.id, networks.of(folder).network.list)
        if !heir, newChatsUntold(in: folder) { network.untold[chat.id] = .init(new: true) }
    }
    /// Whether a chat is blocked by the person's word, and not for want of an answer.
    func blocked(_ chat: OpenChat) -> Bool { network.untold[chat.id] == nil && network.next(chat.id).blocked }

    /// Why single sites can't be blocked for a chat, in a sentence for its page. Nil when they can.
    func sitesRefused(_ chat: OpenChat, on hub: NetworkHub? = nil) -> String? {
        if let why = Self.sitesRefused(chat.tool) { return why }
        if modelElsewhere(chat) != nil, unruled(chat.id) { return "Single sites can’t be blocked here, because the chat’s model isn’t on this Mac." }
        if (hub ?? network).unwatched.contains(chat.id) { return "Single sites can’t be blocked in a chat that isn’t watched." }
        return unruled(chat.id) ? "Single sites can’t be blocked in this chat." : nil
    }
    nonisolated static func sitesRefused(_ tool: String) -> String? {
        let name = Harness.named(tool).name
        if NetworkGateway.harnesses.contains(tool) {
            return "Single sites can’t be blocked for \(name): one program runs the tools of all its chats, and the app can’t tell them apart." + (NetworkBlock.unheld[tool] == nil ? " Block Internet works, for all of them." : "")
        }
        return tool == "codex" ? "\(name) keeps its commands off the internet itself, and asks before one may use it. Single sites can’t be blocked for it. Block Internet works." : nil
    }
    /// Why a chat is not started: its project has sites blocked, and they can't hold for it. It says the ways out.
    static func unruledStart(_ tool: String) -> String {
        guard let why = sitesRefused(tool) else { return unruledStart }
        return "This chat was not started, because its project has sites blocked. " + why + " Take the sites out under the field of the project’s page, or turn Block Internet on there."
    }

    /// The name of the project that Always is said for. Nil for a chat without a project.
    func projectName(of chat: OpenChat) -> String? {
        LooseChats.is(chat.folder) ? nil : URL(fileURLWithPath: ProjectInstructions.owner(chat.folder)).lastPathComponent
    }
    /// The person said something of a site: for one chat, or always, which is for the project's new chats and for this one.
    /// `hub`: the page's, which the checks and the pictures have of their own.
    func say(_ site: String, on: Bool, in chat: OpenChat, always: Bool, on hub: NetworkHub? = nil) {
        guard let name = NetSite.listed(site) else { return }
        let hub = hub ?? network
        if always { networks.save(chat.folder) { $0.set(name, on: on) } }
        // Codex's single sites can't be blocked, but one that was let through can be let through no longer: its switch did nothing.
        guard on || hub.ruleable(chat.id) else { return hub.shutAgain(chat.id, name) }
        hub.arrange(chat.id) { $0.set(name, on: on, given: always) }
    }
    /// Whether the next site that is blocked in a chat starts it again (see `NetSwitches.enclosed`).
    func startsAgain(_ chat: OpenChat, on hub: NetworkHub? = nil) -> Bool { !chat.over && !(hub ?? network).enclosed.contains(chat.id) }

    // MARK: What is let through beside Block Internet

    /// Your Sites of a chat, and of a project.
    func stands(_ chat: OpenChat, on hub: NetworkHub? = nil) -> [SiteStand] {
        if NetworkGateway.harnesses.contains(chat.tool) { return [] }
        let list = (hub ?? network).list(chat.id)
        return list.all.map { site in
            let always = list.given.contains(site.name)
            return SiteStand(site, always: always, keeping: always ? networks.keeping(site.name, in: chat.folder) : networks.keepingChats)
        }
    }
    func stands(project path: String) -> [SiteStand] {
        networks.of(path).network.list.map { SiteStand($0, always: true, keeping: networks.keeping($0.name, in: path)) }
    }
    /// The person let a site through. It counts at once: the chat's proxy decides it anew for each connection. `shares`: they know
    /// that the provider can't be held to this one site.
    func allow(_ asked: Set<NetAllowance>, in chat: OpenChat, always: Bool, shares: Bool, on hub: NetworkHub? = nil) {
        // Only with the internet closed to all but what is let through does it say anything.
        guard allowRefused(chat, on: hub) == nil else { return }
        if always { allow(asked, project: chat.folder, shares: shares) }
        // Where the project has a site above it blocked, its list doesn't take it: then it is this chat's word alone.
        let took = always && asked.allSatisfy { networks.of(chat.folder).network.passes[$0.site]?.covers($0) == true }
        (hub ?? network).allow(chat.id, asked, shares: shares, given: took)
        noteSwitches()
    }
    func allow(_ asked: Set<NetAllowance>, project path: String, shares: Bool) {
        for (site, passes) in Dictionary(grouping: asked, by: \.site) {
            guard let name = NetSite.listed(site), network.refuses?(name) != true, !networks.of(path).network.off.contains(where: { name.hasSuffix("." + $0) }) else { continue }
            networks.save(path) { $0.allow(name, SitePass(Set(passes), shares: shares)) }
        }
    }
    /// A row goes on with another conversation, or anew: what is let through is that one's.
    func takePasses(_ id: UUID, _ tool: String, _ session: String?) {
        var list = network.list(id)
        list.passes = [:]
        if let session, case .said(let mine) = networks.word(tool, session) { for (name, pass) in mine.passes where !list.off.contains(name) { list.allow(name, pass) } }
        network.listed[id] = list.on.isEmpty && list.given.isEmpty ? nil : ChatSites(on: list.on, given: list.given, passes: list.passes)
    }
    /// The person's word on a site goes, whatever it was: for this chat alone, or for the project's new ones.
    func takeBack(_ name: String, in chat: OpenChat, on hub: NetworkHub? = nil) {
        (hub ?? network).takeBack(chat.id, name)
        noteSwitches()
    }
    /// What let a site through goes: its switch in the list. `row`: Block Again, where it stood in no list before and leaves none, unless the
    /// person had blocked it.
    func shutAgain(_ name: String, in chat: OpenChat, row: Bool = false, on hub: NetworkHub? = nil) {
        let hub = hub ?? network
        if row, hub.list(chat.id).passes[name]?.shut != true { hub.takeBack(chat.id, name) } else { hub.shutAgain(chat.id, name) }
        noteSwitches()
    }
    func takeBack(_ name: String, project path: String) { networks.save(path) { $0.remove(name) } }
    /// Another address for a site of a chat's list: it gets the person's word on the old one, which goes. One that was let through is so for
    /// the same ones, after the question that names it. `always`: in the project's list as well.
    func change(_ stand: SiteStand, to site: String, in chat: OpenChat, always: Bool, shares: Bool, on hub: NetworkHub? = nil) {
        let hub = hub ?? network, pass = stand.pass(for: site, shares: shares)
        guard let name = NetSite.listed(site), hub.list(chat.id).changed(stand.name, to: name, pass: pass, given: always) != nil else { return }
        if always { change(stand, to: name, project: chat.folder, shares: shares) }
        hub.change(chat.id, stand.name, to: name, pass: pass, given: always)
        noteSwitches()
    }
    /// The same in a project's list, for its new chats.
    func change(_ stand: SiteStand, to site: String, project path: String, shares: Bool) {
        guard let name = NetSite.listed(site), name != stand.name else { return }
        let pass = stand.pass(for: name, shares: shares)
        if pass != nil, NetAllowance.name(name) == nil || network.refuses?(name) == true || networks.of(path).network.off.contains(where: { $0 != stand.name && name.hasSuffix("." + $0) }) { return }
        networks.save(path) { list in
            list.remove(stand.name)
            if let pass { list.allow(name, pass) } else { list.set(name, on: stand.word != .blocked) }
        }
    }
    /// Tries a site that the person wants to let through, before it is. Only then: until they ask for it, its name is a program's
    /// word, and looking it up would send it out.
    func tryOut(_ host: String) async -> NetTry { await Self.trying(host) }
    #if TESTING
    /// A stand-in: no check reaches a site.
    static var trying: @MainActor (String) async -> NetTry = { _ in .fine }
    #else
    static let trying: @MainActor (String) async -> NetTry = { await NetworkTry.look($0) }
    #endif
    /// Why no site can be let through in a chat, in a sentence for its page. Nil when one can.
    func allowRefused(_ chat: OpenChat, on hub: NetworkHub? = nil) -> String? {
        if NetworkGateway.harnesses.contains(chat.tool) { return NetworkWords.gateway(chat.harness.name) }
        if (hub ?? network).unwatched.contains(chat.id) { return "Single sites can’t be allowed in a chat that isn’t watched." }
        return nil
    }
}
