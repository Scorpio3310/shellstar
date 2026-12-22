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
            return "Single sites can’t be blocked for \(name): one program runs the tools of all its chats, and the app can’t tell them apart. Block Internet works, for all of them."
        }
        return tool == "codex" ? "\(name) keeps its commands off the internet itself, and asks before one may use it. Single sites can’t be blocked for it. Block Internet works." : nil
    }
    /// Why a chat is not started: its project has sites blocked, and they can't hold for it. It says the ways out.
    static func unruledStart(_ tool: String) -> String {
        guard let why = sitesRefused(tool) else { return unruledStart }
        return "This chat was not started, because its project has sites blocked. " + why + " Take the sites out under Network in Project Settings, or turn Block Internet on there."
    }

    /// The name of the project that Always is said for. Nil for a chat without a project.
    func projectName(of chat: OpenChat) -> String? {
        LooseChats.is(chat.folder) ? nil : URL(fileURLWithPath: ProjectInstructions.owner(chat.folder)).lastPathComponent
    }
    /// The person said something of a site: for one chat, or always, which is for the project's new chats and for this one.
    /// `hub`: the page's, which the checks and the pictures have of their own.
    func say(_ site: String, on: Bool, in chat: OpenChat, always: Bool, on hub: NetworkHub? = nil) {
        guard let name = NetSite.listed(site) else { return }
        if always { networks.save(chat.folder) { $0.set(name, on: on) } }
        (hub ?? network).arrange(chat.id) { $0.set(name, on: on, given: always) }
    }
    /// Whether the next site that is blocked in a chat starts it again (see `NetSwitches.enclosed`).
    func startsAgain(_ chat: OpenChat, on hub: NetworkHub? = nil) -> Bool { !chat.over && !(hub ?? network).enclosed.contains(chat.id) }
}
