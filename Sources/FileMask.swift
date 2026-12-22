import Foundation
import Synchronization

/// Who may read a new file. What the app writes for itself is for this account alone: it takes the mask 077 as it begins.
/// Every program inherits the mask of the one that starts it, and one that works in the person's folders is to make files as
/// it would from Terminal, or a built site can't be served and a script can't be run by anybody else. So such a program
/// gets the mask back that the app was started with.
///
/// The mask is the whole process's, and the app writes on many threads. Changed for a moment around a start, it would open
/// whatever another thread makes just then. So the program that is started changes it, and not the app (`handing`).
enum FileMask {
    /// The mask the app, or its helper, was started with. Nil before `begin`, as in the checks: then nothing is changed.
    private static let given = Mutex<mode_t?>(nil)
    static let own: mode_t = 0o077
    private static var usual: mode_t? { given.withLock { $0 } }

    /// First of all, before anything is written.
    static func begin() {
        let before = umask(own)
        given.withLock { $0 = before }
    }
    #if TESTING
    static func end(_ mask: mode_t) {
        umask(mask)
        given.withLock { $0 = nil }
    }
    #endif

    /// A command as it is to be started for the person's folders. A system shell that reads no file of anybody's sets the
    /// mask and becomes the command, in the same process and with the same open files. Used for a program that is there:
    /// one that isn't fails to start, as ever.
    static func handing(_ command: [String]) -> [String] {
        guard let usual, usual != own, let program = command.first, access(program, X_OK) == 0, access(shell, X_OK) == 0 else { return command }
        return [shell, "-c", "umask " + String(usual, radix: 8) + "; exec \"$@\"", "sh"] + command
    }
    /// Not `/bin/sh`, which the Mac's owner can make another shell of.
    private static let shell = "/bin/dash"

    /// Right before this process becomes another program, as the helper becomes the harness.
    static func giveBack() {
        if let usual { umask(usual) }
    }

    /// Makes a folder of the person's, and those above it that are missing, as another program would have.
    static func makeFolder(_ url: URL) throws {
        var missing: [String] = [], at = url
        while at.path != "/", !fm.fileExists(atPath: at.path) {
            missing.append(at.path)
            at.deleteLastPathComponent()
        }
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        if let usual { for path in missing { chmod(path, 0o777 & ~usual) } }
    }
    /// A file that the app has just made in a folder of the person's.
    static func open(_ url: URL) {
        if let usual { chmod(url.path, 0o666 & ~usual) }
    }

    // MARK: The app's own folders

    /// The folders of the app's own, in this account's home. A harness that is kept to its project, or off the internet, writes
    /// its conversations and databases into some of them, with the usual mask: what keeps those private is the folder.
    static func folders(home: URL = homeURL) -> [URL] {
        [home.appendingPathComponent(".config/shellstar")]
            + ["Application Support", "Caches", "Logs"].map { home.appendingPathComponent("Library/\($0)/Shellstar") }
    }
    /// Closes them to every other account, with the folders in them two levels down, whoever made them and when. Not what is in
    /// `Chats`: the chats without a project have their folders there, which are the person's.
    static func close(_ folders: [URL] = folders()) {
        for folder in folders { close(folder.path, deeper: 2, link: true) }
    }
    private static func close(_ path: String, deeper: Int, link: Bool = false) {
        var info = stat()
        guard (link ? stat(path, &info) : lstat(path, &info)) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() else { return }
        if info.st_mode & 0o077 != 0 { chmod(path, info.st_mode & 0o7700) }
        guard deeper > 0, !path.hasSuffix("/Chats") else { return }
        for name in (try? fm.contentsOfDirectory(atPath: path)) ?? [] { close(path + "/" + name, deeper: deeper - 1) }
    }
}
