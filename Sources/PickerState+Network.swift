import Foundation

// Block Internet and Quiet in the window.
extension PickerState {
    /// What a chat starts with. One that takes the place of an ended chat in the window, or of one that stopped to go
    /// on with another model, runs as that one did; a new chat, and a row kept from the app's last run, take the
    /// settings for new chats.
    func switches(replacing: OpenChat?) -> ChatNetwork {
        guard let replacing, !replacing.dormant, replacing.over || replacing.trouble != nil,
              terminals.chats.contains(where: { $0 === replacing }) else { return network.newChat }
        return network.switches(of: replacing.id)
    }
}
