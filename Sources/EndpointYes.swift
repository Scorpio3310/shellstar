import Foundation
import SwiftUI
import Synchronization

/// Which server outside this Mac the person said that chats may go to: its scheme, host and port (`EndpointSettings.origin`).
///
/// The settings folder has the endpoint's address, and any program of a chat can write there. So a file names an address and never
/// allows one: the yes is the app's own record in the login keychain, believed only as the app wrote it itself (`NetworkKeychain`,
/// `strict`). macOS never asks the person for it. While it can't be read, as with a locked screen, there is no yes for now, and it is
/// looked at again; what the person says meanwhile counts and is written later. One at a time, as there is one endpoint. An endpoint on
/// this Mac needs none, and nothing is read for it.
enum EndpointYes {
    private struct Kept: Codable { var origin: String }
    private enum Reading { case none, asking, locked, done }
    private struct State {
        var vault: (any NetworkVault)?
        /// What the app gave the program it started for one of its own chats.
        var handed: String?
        var origin: String?
        var reading = Reading.none
        /// Said in this run: what is read after that is older.
        var said = false
        var unwritten = false
        var ticks = false
        var round = 0
    }
    private static let state = Mutex(State())
    private static let times = Mutex((patience: 0.25, pause: 10.0))
    private static let line = DispatchQueue(label: "Endpoint's yes", qos: .userInitiated)
    /// The approved address in the environment of a chat that the app starts on it. Its helper goes by that, and reads the Keychain only
    /// without it: the address in the file may be another by then.
    static let variable = "SHELLSTAR_ENDPOINT_YES"

    /// The app and its helper set it as they start. Without one a yes counts until the program ends, so no check gets to the person's Keychain.
    static var vault: (any NetworkVault)? {
        get { state.withLock { $0.vault } }
        set { state.withLock { $0 = State(vault: newValue, round: $0.round + 1) } }
    }
    static func hand(_ origin: String?) { state.withLock { $0.handed = origin } }
    /// How long the first look is waited for, and the time between two looks at a Keychain that is locked, in seconds.
    static var patience: Double { get { times.withLock { $0.patience } } set { times.withLock { $0.patience = newValue } } }
    static var pause: Double { get { times.withLock { $0.pause } } set { times.withLock { $0.pause = newValue } } }
    /// Nobody knows yet whether there is one.
    static var waiting: Bool { state.withLock { $0.reading == .asking || $0.reading == .locked } }

    /// Whether the person said yes to this server.
    static func allows(_ origin: String) -> Bool {
        guard !origin.isEmpty else { return false }
        if state.withLock({ $0.handed == origin }) { return true }
        let first = state.withLock { state -> Int? in
            guard state.vault != nil, state.reading == .none, !state.said else { return nil }
            state.reading = .asking
            return state.round
        }
        if let first {
            let there = DispatchSemaphore(value: 0)
            line.async { work(first); there.signal() }
            _ = there.wait(timeout: .now() + patience)
        }
        return state.withLock { $0.origin == origin }
    }
    /// The person's yes to a server, in the place of the one before; or nil, once the endpoint is no longer there.
    static func say(_ origin: String?) {
        let round = state.withLock { state in
            state.origin = origin
            state.said = true
            state.reading = .done
            state.unwritten = state.vault != nil
            return state.round
        }
        line.async { work(round) }
    }
    /// Once it is known whether there is one.
    static func answered() async {
        while waiting { do { try await Task.sleep(for: .milliseconds(100)) } catch { return } }
    }
    /// Once what was asked for so far is done.
    static func settled() async { await withCheckedContinuation { done in line.async { done.resume() } } }

    /// Writes what is not written, reads what is not read, and comes back later while the Keychain is locked.
    private static func work(_ round: Int) {
        let now = state.withLock { $0.round == round ? $0 : nil }
        guard let now, let vault = now.vault else { return }
        if now.unwritten {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            let written = vault.write(now.origin.flatMap { try? encoder.encode(Kept(origin: $0)) })
            // Refused, and not locked: it counts until the app quits.
            if written || vault.open { state.withLock { if $0.round == round, $0.origin == now.origin { $0.unwritten = false } } }
        } else if now.reading == .asking || now.reading == .locked {
            let word = vault.read()
            state.withLock { state in
                guard state.round == round, !state.said else { return }
                switch word {
                case .locked: state.reading = .locked; return
                case .holds(let data): state.origin = kept(data)
                case .empty, .refused, .replaced: break
                }
                state.reading = .done
            }
        }
        let again = state.withLock { state in
            guard state.round == round, !state.ticks, state.unwritten || state.reading == .locked else { return false }
            state.ticks = true
            return true
        }
        if again {
            line.asyncAfter(deadline: .now() + pause) {
                state.withLock { if $0.round == round { $0.ticks = false } }
                work(round)
            }
        }
    }
    private static func kept(_ data: Data) -> String? {
        guard let origin = (try? JSONDecoder().decode(Kept.self, from: data))?.origin, !origin.isEmpty, EndpointSettings(url: origin).origin == origin else { return nil }
        return origin
    }
}

/// A question before anything of the person's goes to a computer other than this Mac: whether the endpoint's address in the settings may
/// be used, and whether a chat that has begun goes on there with all that was said in it.
struct OutsideRequest: Equatable {
    enum What: Equatable {
        case endpoint(EndpointSettings)
        case move(chat: UUID, model: String, engine: EngineKind)
    }
    let what: What
    let host: String
    /// Asked in the Settings window, and answered there.
    var settings = false

    var title: String {
        switch what {
        case .endpoint: "Send Chats to \(host)?"
        case .move: "Move This Chat to \(host)?"
        }
    }
    var button: String {
        switch what {
        case .endpoint: "Send Chats There"
        case .move: "Move"
        }
    }
    var words: String {
        switch what {
        case .endpoint(let settings): "The custom endpoint's address is \(settings.url). If you didn't set it yourself, choose Cancel.\n\n" + EndpointSettings.question(settings)
        case .move: "That is not this Mac. The whole conversation so far goes there, with what the chat has read, and so does everything you write from now on."
        }
    }
}

/// Return takes Cancel: nothing leaves this Mac because of a key that was meant for something else. The window then has no key left
/// for Escape and Command-period, so the app takes those itself (`PickerState.cancelsOutside`).
struct OutsideConfirmation: ViewModifier {
    let state: PickerState
    var settings = false

    func body(content: Content) -> some View {
        content.alert(state.outsideRequest?.title ?? "Send this to another computer?", isPresented: Binding(
            get: { state.outsideRequest?.settings == settings && state.asksOutside },
            set: { if !$0 { state.outsideRequest = nil } }), presenting: state.outsideRequest) { request in
            Button(request.button) { state.confirmOutside(request) }
            Button("Cancel", role: .cancel) { state.outsideRequest = nil }.keyboardShortcut(.defaultAction)
        } message: { Text($0.words) }
    }
}
