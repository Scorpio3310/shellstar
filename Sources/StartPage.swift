import SwiftUI

extension PickerState {
    /// The page stands for a window without a project: Chats is not in the list, and nothing of it is on the disk before its first
    /// chat begins (`beginChats`).
    var starts: Bool { !path.isEmpty && LooseChats.is(path) && !projects.contains { $0.path == path } }
}
