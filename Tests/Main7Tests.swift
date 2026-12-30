// The main checks, part 7: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    // MARK: - Built-in terminal
    //
    // The checks for chats that run in the window. The real launcher script, Claude Code and oMLX are never
    // run: a stand-in script does what a file in the project folder tells it, the shell is /bin/sh, which
    // reads no one's files, the home folder is a throwaway, and the terminal views sit in a window that is
    // never put on screen. A terminal that is not on screen draws nothing, so everything is checked as text.

    /// The stand-in for Shellstar.command. It notes what it was started with, then does what the folder's plan says.
    nonisolated static let stub = #"""
    #!/bin/sh
    printf '%s\0' "$@" > "$3/args"
    env > "$3/env"
    pwd -P > "$3/cwd"
    echo $$ > "$3/pid"
    . "$3/plan"
    """#
    /// Does what it is told on its input, one word a line.
    nonisolated static let console = #"""
    echo READY
    while IFS= read -r cmd; do
      case "$cmd" in
        bell) printf '\a' ;;
        n9) printf '\033]9;Build finished\007' ;;
        n99) printf '\033]99;i=1;Build finished\033\\' ;;
        n777) printf '\033]777;notify;Claude;Done\007' ;;
        s-idle) printf '\033]7501;state=idle:app=claude-code\007' ;;
        s-work) printf '\033]7501;state=working:app=claude-code\007' ;;
        s-done) printf '\033]7501;state=done:app=claude-code\007' ;;
        s-error) printf '\033]7501;state=error:app=claude-code\007' ;;
        s-ask) printf '\033]7501;state=blocked:app=claude-code:kind=question:msg=YW5zd2VyOiBXaGljaCBjb2xvdXI/\007' ;;
        s-permit) printf '\033]7501;state=blocked:app=claude-code:kind=permission:msg=YXBwcm92ZSBCYXNoOiBlY2hvIGhp\007' ;;
        title) printf '\033]2;evil\342\200\256exe.txt\302\205next   line\007' ;;
        long) printf '\033]2;'; printf 'A%.0s' $(seq 1 10000); printf '\007' ;;
        quit) exit 0 ;;
        x-*) exit "${cmd#x-}" ;;
      esac
      echo "did:$cmd"
    done
    """#

    static func until(_ limit: Duration = .seconds(15), _ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), deadline = clock.now + limit
        while !done() {
            if clock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return true
    }
    /// Everything the terminal holds, scrollback included, as text.
    static func screen(_ chat: OpenChat) -> String {
        String(decoding: chat.view.getBufferAsData(), as: UTF8.self).replacingOccurrences(of: "\0", with: " ")
    }
    static func number(_ folder: URL, _ file: String) -> pid_t? {
        (try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8))
            .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    /// No longer running. A process that has exited and waits to be collected counts as gone.
    static func gone(_ pid: pid_t?) -> Bool {
        guard let pid else { return false }
        return ProcessTree.entry(pid).map(\.zombie) ?? true
    }
    /// Puts a terminal where the window would: in a container, in a window that is never shown.
    static func host(_ chat: OpenChat, in terminals: OpenChats) -> (NSWindow, TerminalContainer) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let container = TerminalContainer(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        window.contentView = container
        container.show(chat, view: chat.view, theme: terminals.theme)
        return (window, container)
    }
    /// How many pseudo-terminals this process holds open, counted by their controlling ends.
    static func masters() -> Int {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return (0 ..< min(getdtablesize(), 4096)).count { fcntl($0, F_GETPATH, &path) == 0 && strcmp(path, "/dev/ptmx") == 0 }
    }
    static func resident() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size) : 0
    }

    static func terminal(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("terminal")
        let throwaway = root.appendingPathComponent("home")
        try fm.createDirectory(at: throwaway, withIntermediateDirectories: true)
        let script = root.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        func project(_ name: String, _ plan: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try plan.write(to: url.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
            return url
        }
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "0.4.0"
        // What an app that was started from another terminal would have, and must not pass on.
        setup.environment = ["HOME": throwaway.path, "PATH": "/usr/bin:/bin", "SHELLSTAR_KEEP": "kept", "TERM": "dumb",
                             "TERM_PROGRAM": "Apple_Terminal", "TERM_PROGRAM_VERSION": "455", "TERM_SESSION_ID": "w0t0p0:1",
                             "ITERM_SESSION_ID": "w0t1p0", "KITTY_WINDOW_ID": "3", "COLUMNS": "80", "SHELLSTAR_EMBEDDED": "0"]

        // MARK: What is decided without a process

        let zsh = ChatShell.named("/bin/zsh"), bash = ChatShell.named("/bin/bash")
        let command = ["/a b/Shellstar.command", "--native", "new", "/p", "m", "claude"]
        check(zsh.arguments(command) == ["-l", "-i", "-c", "exec \"$@\"", "zsh"] + command
              && bash.path == "/bin/bash" && bash.arguments(command) == ["-l", "-i", "-c", "exec \"$@\"", "bash"] + command,
              "zsh and bash run the script as an interactive login shell, with the command as positional parameters")
        check(ChatShell(path: "/opt/homebrew/bin/fish").arguments(command) == ["-l", "-i", "-c", "exec $argv", "--"] + command,
              "fish takes the same command through $argv")
        check(ChatShell.named("/bin/tcsh") == zsh && ChatShell.named(nil) == zsh && ChatShell.named("/nowhere/zsh") == zsh
              && ChatShell.named("bash") == zsh && ChatShell.named("/bin/sh") == zsh && ChatShell.account.flags == ["-l", "-i"],
              "Any other shell, and one that is not there, gives way to /bin/zsh")

        let made = ChatEnvironment.make(setup.environment, version: "0.4.0", language: "sl_SI.UTF-8")
        check(made["TERM"] == "xterm-256color" && made["COLORTERM"] == "truecolor" && made["TERM_PROGRAM"] == "Shellstar"
              && made["TERM_PROGRAM_VERSION"] == "0.4.0" && made["SHELLSTAR_EMBEDDED"] == "1" && made["LANG"] == "sl_SI.UTF-8",
              "A chat is told which terminal it runs in, and that the app shows the end itself")
        let foreign = ["TERMINFO", "TERMINFO_DIRS", "TERMCAP", "ITERM_PROFILE", "LC_TERMINAL", "LC_TERMINAL_VERSION", "VTE_VERSION", "WINDOWID",
                       "TMUX", "TMUX_PANE", "STY", "LINES", "KITTY_PID", "WEZTERM_PANE", "GHOSTTY_BIN_DIR", "ALACRITTY_SOCKET", "WARP_IS_LOCAL_SHELL_SESSION",
                       "KONSOLE_VERSION"]
        let dressed = ChatEnvironment.make(Dictionary(uniqueKeysWithValues: foreign.map { ($0, "x") }).merging(["KEEP": "1", "TERMINAL_EMULATOR": "kept"]) { $1 },
                                           version: "0.4.0", language: "x")
        check(foreign.allSatisfy { dressed[$0] == nil } && dressed["KEEP"] == "1" && dressed["TERMINAL_EMULATOR"] == "kept",
              "tmux, screen, iTerm, kitty, WezTerm, Ghostty, Alacritty, Warp and Konsole leave no trace in a chat's environment")
        check(made["TERM_SESSION_ID"] == nil && made["ITERM_SESSION_ID"] == nil && made["KITTY_WINDOW_ID"] == nil && made["COLUMNS"] == nil
              && made["SHELLSTAR_KEEP"] == "kept" && made["HOME"] == throwaway.path && made["PATH"] == "/usr/bin:/bin",
              "Another terminal's identity is not passed on, and everything else is")
        check(ChatEnvironment.make(["LANG": "de_DE.UTF-8"], version: "0.4.0", language: "x")["LANG"] == "de_DE.UTF-8"
              && ChatEnvironment.make(["LC_ALL": "C"], version: "0.4.0", language: "x")["LANG"] == nil
              && ChatEnvironment.make(["LANG": ""], version: "0.4.0", language: "x")["LANG"] == "x"
              && ChatEnvironment.language(Locale(identifier: "sl_SI")) == "sl_SI.UTF-8"
              && ChatEnvironment.language(Locale(identifier: "xx_QQ")) == "en_US.UTF-8",
              "A UTF-8 locale is set only when the app has none")
        check(ChatEnvironment.list(["B": "2", "A": "1=1"]) == ["A=1=1", "B=2"], "The environment is handed over as KEY=VALUE in a fixed order")

        let plain = try project("Plain", "exit 0")
        func refused(_ mode: ChatMode, _ path: String, _ model: String, _ session: String? = nil, with other: ChatSetup? = nil) -> LauncherError? {
            do { _ = try ChatLaunch.make(mode: mode, path: path, model: model, session: session, setup: other ?? setup); return nil }
            catch { return error as? LauncherError }
        }
        let session = sample[0].id
        var absent = setup, locked = setup, directory = setup
        absent.script = { nil }
        let dull = root.appendingPathComponent("dull.command")
        try stub.write(to: dull, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dull.path)
        locked.script = { dull.path }
        directory.script = { root.path }
        check(refused(.new, plain.path, large, with: absent) == .script && refused(.new, plain.path, large, with: locked) == .script
              && refused(.new, plain.path, large, with: directory) == .script,
              "A script that is missing, not executable or a folder starts nothing")
        check(refused(.new, plain.path, "-rf") == .invalid && refused(.new, plain.path, "") == .invalid
              && refused(.new, plain.path, "a\nb") == .invalid && refused(.new, "relative", large) == .invalid
              && refused(.new, plain.path + "\u{7}", large) == .invalid && refused(.resume, plain.path, large, "not-a-uuid") == .invalid
              && refused(.new, plain.path, large, session) == .invalid && refused(.continue, plain.path, large, session) == .invalid,
              "A model that reads as an option, a control character, a relative folder and a stray session are refused")
        check(refused(.new, root.appendingPathComponent("Gone").path, large) == .missing && refused(.new, script.path, large) == .missing,
              "A folder that is gone, or a file in its place, starts nothing")
        let resumed = try ChatLaunch.make(mode: .resume, path: plain.path, model: large, session: session, setup: setup)
        check(resumed.executable == "/bin/sh" && resumed.directory == plain.path && resumed.start == throwaway.path
              && (try? ChatLaunch.make(mode: .new, path: plain.path, model: large, setup: { var bare = setup; bare.environment["HOME"] = "relative"; return bare }()))?.start == "/"
              && resumed.arguments == ["-c", "exec \"$@\"", "sh", script.path, "--native", "resume", plain.path, large, "claude", session]
              && resumed.environment.contains("SHELLSTAR_EMBEDDED=1") && resumed.environment == resumed.environment.sorted(),
              "A launch is the shell, the script and its arguments one by one, the folder and the environment")
        func unfit(_ mode: ChatMode, _ tool: String, _ session: String? = nil) -> LauncherError? {
            do { _ = try ChatLaunch.make(mode: mode, path: plain.path, model: large, tool: tool, session: session, setup: setup); return nil }
            catch { return error as? LauncherError }
        }
        let goingOn = try ChatLaunch.make(mode: .continue, path: plain.path, model: large, tool: "codex", setup: setup)
        check(Array(goingOn.arguments.suffix(5)) == ["--native", "continue", plain.path, large, "codex"]
              && unfit(.new, "codex") == nil && unfit(.resume, "codex") == nil && unfit(.new, "newcomer") == nil,
              "Another harness is handed over by its name, after the model")
        let byID = try ChatLaunch.make(mode: .resume, path: plain.path, model: large, tool: "codex", session: session, setup: setup)
        let spoken = "ses_d8ca1c199ffem3B4urW3MF7Vn9"
        let bySes = try ChatLaunch.make(mode: .resume, path: plain.path, model: large, tool: "opencode", session: spoken, setup: setup)
        check(Array(byID.arguments.suffix(6)) == ["--native", "resume", plain.path, large, "codex", session]
              && Array(bySes.arguments.suffix(6)) == ["--native", "resume", plain.path, large, "opencode", spoken],
              "Codex and OpenCode are handed one chat by its id as well, each by an id of its own kind")
        check(unfit(.resume, "codex", spoken) == .invalid && unfit(.resume, "opencode", session) == .invalid && unfit(.resume, "hermes", session) == .invalid
              && unfit(.new, "codex", session) == .invalid && unfit(.continue, "openclaw") == .invalid
              && unfit(.resume, "opencode") == .invalid && unfit(.continue, "newcomer") == .invalid
              && ["Codex", "codex_app", "claude_desktop", "dsh", "", "--help", "../claude", "co dex", "claude\n"].allSatisfy { unfit(.new, $0) == .invalid },
              "A harness without such a way to start, a desktop app and a name oMLX could not take start nothing")
        check(ChatCall().said(of: "Codex") == ChatCall(headline: "Codex is waiting for you") && ChatCall().said(of: "Codex").plain
              && ChatCall.done.said(of: "Pi").headline == "Pi is done" && ChatCall().said(of: "Claude Code") == ChatCall()
              && ChatActivity.call(kind: "permission", message: "approve Bash: ls").said(of: "Hermes Agent")
                  == ChatCall(headline: "Hermes Agent asks for permission", text: "approve Bash: ls")
              && ChatCall(headline: "Something else", text: "x").said(of: "Codex").headline == "Something else",
              "What a waiting chat says names the harness that runs in it")
        let ringing = OpenChat.still(folder: plain.path, model: large, tool: "codex", phase: .running, attention: true)
        check(ringing.subtitle == "Codex is waiting for you" && ringing.harness.id == "codex"
              && OpenChat.still(folder: plain.path, model: large, tool: "hermes", phase: .ended(1)).outcome == "Hermes Agent stopped (exit code 1)"
              && OpenChat.still(folder: plain.path, model: large, phase: .ended(1)).outcome == "Claude Code stopped (exit code 1)"
              && OpenChat.still(folder: plain.path, model: large, tool: "pi", phase: .ended(128 + SIGKILL)).outcome == "Pi stopped (SIGKILL)"
              && OpenChat.still(folder: plain.path, model: large, phase: .ended(130)).outcome == "Chat ended",
              "A chat knows its harness: the sidebar and the bar under an ended chat call it by its name")
        check(ChatMode(rawValue: "continue") == .continue && ChatMode(rawValue: "new")?.label == "New chat"
              && ChatMode.continue.label == "Continued chat" && ChatMode.resume.label == "Resumed chat" && ChatMode(rawValue: "menu") == nil,
              "The three ways to start a chat, and what each is called until it has a title")

        check(TerminalText.plain("  Fix\tthe \n\n build\u{7}  ") == "Fix the build" && TerminalText.plain("\u{1B}[31mred\u{1B}[0m") == "[31mred [0m"
              && TerminalText.plain("evil\u{202E}txt.exe\u{200B}\u{2066}!") == "eviltxt.exe!" && TerminalText.plain("a\u{2028}b\u{85}c") == "a b c"
              && TerminalText.plain("👨‍👩‍👧 Družina š") == "👨‍👩‍👧 Družina š" && TerminalText.plain("") == "" && TerminalText.plain("\u{0}\u{1}") == "",
              "A title becomes one line of plain text: no control characters, no hidden direction marks, emoji intact")
        let tower = TerminalText.plain("a" + String(repeating: "\u{301}", count: 500) + "e\u{301}\u{308}nd")
        check(Array(tower.unicodeScalars) == Array(("a" + String(repeating: "\u{301}", count: 4) + "e\u{301}\u{308}nd").unicodeScalars),
              "A letter keeps four combining marks and no more, so a title cannot be drawn over the rows around it")
        let endless = TerminalText.plain(String(repeating: "A", count: 10_000)), huge = TerminalText.plain(String(repeating: "\u{7}", count: 5_000_000) + "x")
        check(endless.count == 80 && endless.hasSuffix("…") && TerminalText.plain(String(repeating: "é", count: 80)).count == 80
              && TerminalText.plain("abcdef", limit: 4) == "abc…" && huge.isEmpty,
              "A title of any length is cut to 80 characters, and cleaning it costs a bounded amount of work")

        let awkward = "/Users/me/My Files (1)/it's \"$HOME\" `id` & more;*?[x]{y}<z>|~#!\\end/š đ č 名前.txt"
        check(DroppedPaths.quoted(awkward)
              == ##"/Users/me/My\ Files\ \(1\)/it\'s\ \"\$HOME\"\ \`id\`\ \&\ more\;\*\?\[x\]\{y\}\<z\>\|\~\#\!\\end/š\ đ\ č\ 名前.txt"##
              && DroppedPaths.quoted("/plain/path-1.2_3+4@5%6=7:8,9") == "/plain/path-1.2_3+4@5%6=7:8,9",
              "A dropped path gets a backslash before every character a shell would read as something else, as in Terminal")
        check(DroppedPaths.text([URL(fileURLWithPath: "/a b"), URL(string: "https://example.com/x")!, URL(fileURLWithPath: "/c\nd"), URL(fileURLWithPath: "/e")])
              == "/a\\ b /e " && DroppedPaths.text([]) == "",
              "Dropped files are typed with a space after each. A link, and a name with a line break in it, are left out")
        check(DroppedPaths.text(["/t/👩‍💻 notes.txt", "/t/🏳️‍🌈", "/t/soft\u{AD}hyphen"].map { URL(fileURLWithPath: $0) })
              == "/t/👩‍💻\\ notes.txt /t/🏳️‍🌈 /t/soft\u{AD}hyphen "
              && ["/t/gnp\u{202E}exe.txt", "/t/a\u{200E}b", "/t/a\u{2066}b", "/t/a\u{1B}[201~b", "/t/a\rb", "/t/a\tb", "/t/a\u{7F}b", "/t/a\u{85}b", "/t/a\u{2028}b", ""]
                .allSatisfy { !DroppedPaths.typable($0) } && DroppedPaths.typable("/t/ž 名前 (1).txt"),
              "A name with an emoji that is made of several is typed like any other. One with a control character or a mark that turns the text around is left out")
        let unquoted = Process(), words = Pipe()
        unquoted.executableURL = URL(fileURLWithPath: "/bin/sh")
        unquoted.arguments = ["-c", "printf '%s' " + DroppedPaths.quoted(awkward)]
        unquoted.standardOutput = words
        unquoted.standardInput = FileHandle.nullDevice
        try unquoted.run()
        let read = String(decoding: words.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unquoted.waitUntilExit()
        check(read == awkward, "A shell reads the quoted path back as the very same name")

        let shift = NSEvent.ModifierFlags.shift
        check(TerminalKeys.lineFeed(keyCode: 36, modifiers: shift, enhanced: false, composing: false)
              && TerminalKeys.lineFeed(keyCode: 76, modifiers: [.shift, .capsLock, .numericPad], enhanced: false, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: shift, enhanced: true, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: shift, enhanced: false, composing: true)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: [], enhanced: false, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: [.shift, .command], enhanced: false, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: [.shift, .option], enhanced: false, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 49, modifiers: shift, enhanced: false, composing: false),
              "Shift+Return becomes a line feed only for a program that has not asked for the kitty keyboard protocol")

        check(TerminalFont.clamped(3) == 10 && TerminalFont.clamped(99) == 24 && TerminalFont.clamped(13) == 13 && TerminalFont.standard == 13
              && TerminalFont.font(16).pointSize == 16 && TerminalFont.font(16).isFixedPitch && TerminalFont.font(300).pointSize == 24,
              "Terminal text is the system's monospaced font, between 10 and 24 points")
        let standardFont = TerminalFont.font(16).fontName, menlo = TerminalFont.font(16, family: "Menlo")
        check(menlo.fontName == "Menlo-Regular" && menlo.pointSize == 16 && TerminalFont.font(99, family: "menlo").pointSize == 24
              && TerminalFont.font(16, family: "No Such Font 4711").fontName == standardFont
              && TerminalFont.font(16, family: "Helvetica").fontName == standardFont && TerminalFont.font(16, family: ".AppleSystemUIFont").fontName == standardFont
              && TerminalFont.font(16, family: TerminalFont.system).fontName == standardFont,
              "A terminal font is asked for by its family. One that is missing, or whose letters differ in width, gives way to the system's")
        let offered = TerminalFont.families()
        check(offered.contains("Menlo") && offered.contains("Courier New") && !offered.contains("Helvetica") && !offered.contains { $0.hasPrefix(".") }
              && offered == offered.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
              && TerminalFont.usable("Menlo") && TerminalFont.usable(TerminalFont.system) && !TerminalFont.usable("Helvetica")
              && !TerminalFont.usable("No Such Font 4711"),
              "The fonts on offer are the installed families whose letters are all one width, by name")
        for theme in [TerminalTheme.light, .dark] {
            check(theme.palette.count == 16 && TerminalTheme.contrast(theme.text, theme.background) >= 12
                  && theme.palette.dropFirst().allSatisfy { TerminalTheme.contrast($0, theme.background) >= 4.5 }
                  && TerminalTheme.contrast(theme.palette[0], theme.background) >= (theme.dark ? 1.5 : 4.5)
                  && TerminalTheme.contrast(theme.text, theme.selection) >= 4.5,
                  "Every ANSI colour reads on the \(theme.dark ? "dark" : "light") background, and black can be told from the dark one")
        }
        check(TerminalTheme.contrast(0x000000, 0xFFFFFF) > 20.9 && TerminalTheme.contrast(0x777777, 0x777777) == 1
              && TerminalTheme.of(dark: true) == .dark && TerminalTheme.isDark(NSAppearance(named: .darkAqua)!)
              && !TerminalTheme.isDark(NSAppearance(named: .aqua)!), "Contrast is counted as WCAG does, and the theme follows the appearance")

        let display = CGRect(x: 0, y: 0, width: 1440, height: 875)
        check(LauncherLayout.roomy(CGRect(x: 300, y: 200, width: 836, height: 660), within: display) == CGRect(x: 300, y: 180, width: 1000, height: 680)
              && LauncherLayout.roomy(CGRect(x: 100, y: 100, width: 1200, height: 800), within: display) == CGRect(x: 100, y: 100, width: 1200, height: 800)
              && LauncherLayout.roomy(CGRect(x: 900, y: 10, width: 742, height: 482), within: display) == CGRect(x: 440, y: 0, width: 1000, height: 680)
              && LauncherLayout.roomy(CGRect(x: 0, y: 0, width: 742, height: 482), within: CGRect(x: 0, y: 25, width: 900, height: 600)) == CGRect(x: 0, y: 25, width: 900, height: 600),
              "The window grows to about 1000 × 680 from its top left corner, stays on the screen, and a larger one is left alone")

        let listed = [ProcessEntry(pid: 100, parent: 50, group: 100), ProcessEntry(pid: 101, parent: 100, group: 100),
                      ProcessEntry(pid: 102, parent: 101, group: 102), ProcessEntry(pid: 103, parent: 1, group: 103),
                      ProcessEntry(pid: 104, parent: 103, group: 104), ProcessEntry(pid: 105, parent: 1, group: 105),
                      ProcessEntry(pid: 106, parent: 102, group: 106), ProcessEntry(pid: 107, parent: 100, group: 100, zombie: true),
                      ProcessEntry(pid: 1, parent: 0, group: 1), ProcessEntry(pid: 200, parent: 50, group: 200)]
        // 103 is a background job whose parent has gone: it kept the session. 106 left the session, and its parent is still there.
        let sessions: [pid_t: pid_t] = [100: 100, 101: 100, 102: 100, 103: 100, 104: 100, 105: 105, 106: 106, 200: 200, 1: 1]
        check(ProcessTree.members(of: 100, in: listed, session: { sessions[$0] ?? -1 }).map(\.pid) == [100, 101, 102, 103, 104, 106]
              && ProcessTree.members(of: 1, in: listed, session: { _ in 1 }).isEmpty && ProcessTree.members(of: 0, in: listed, session: { _ in 0 }).isEmpty
              && ProcessTree.survivors(of: [ProcessEntry(pid: 103, parent: 1, group: 103), ProcessEntry(pid: 105, parent: 1, group: 105, started: 9)], in: listed).map(\.pid) == [103, 104],
              "A chat's processes are its group, its session and what those started. A reused number is not taken for the old process")
        let reused = ProcessEntry(pid: 100, parent: 50, group: 100, started: 5)
        check(ProcessTree.left(by: ProcessEntry(pid: 100, parent: 50, group: 100), in: listed, session: { sessions[$0] ?? -1 }).map(\.pid) == [100, 101, 102, 103, 104, 106]
              && ProcessTree.left(by: reused, in: listed, session: { sessions[$0] ?? -1 }).isEmpty
              && ProcessTree.left(by: ProcessEntry(pid: 300, parent: 50, group: 300, started: 5),
                                  in: listed + [ProcessEntry(pid: 301, parent: 1, group: 300)], session: { _ in -1 }).map(\.pid) == [301],
              "What a shell left behind is found by its number only while no later process has that number")
        check(reused != ProcessEntry(pid: 100, parent: 50, group: 100, started: 6) && reused == ProcessEntry(pid: 100, parent: 1, group: 7, started: 5, zombie: true)
              && Set([reused]).contains(ProcessEntry(pid: 100, parent: 1, group: 7, started: 5)) && ![reused].contains(ProcessEntry(pid: 100, parent: 50, group: 100, started: 6)),
              "Two entries are the same process when number and start time agree, whatever else has changed")
        let own = ProcessTree.entry(getpid())
        check(own?.pid == getpid() && own?.parent == getppid() && own?.zombie == false && (own?.started ?? 0) > 0 && own.map(ProcessTree.alive) == true
              && ProcessTree.table().contains { $0.pid == getpid() } && ProcessTree.entry(1) == nil && ProcessTree.entry(-5) == nil
              && !ProcessTree.alive(ProcessEntry(pid: getpid(), parent: 1, group: 1, started: 1)),
              "The process table is read from the kernel, and a process is known by its number and its start time")
        check(await ProcessTree.end(ProcessTree.Targets()).isEmpty, "Ending nothing takes no time")

        let config = Store(root.appendingPathComponent("config"))
        check(config.chatPlace == .window && config.fontSize == 13 && !config.terminal, "Without a settings file chats open in the window, at 13 points")
        try config.setChatPlace(.terminal)
        try config.setFontSize(40)
        check(config.chatPlace == .terminal && config.fontSize == 24 && Store(config.dir).chatPlace == .terminal
              && (try? String(contentsOf: config.file("chats"), encoding: .utf8)) == "terminal\n"
              && (try? String(contentsOf: config.file("font-size"), encoding: .utf8)) == "24\n" && !config.terminal,
              "Where chats open and the text size are kept in the launcher's settings folder, apart from the launcher's own interface")
        try "nonsense\n".write(to: config.file("chats"), atomically: true, encoding: .utf8)
        try "huge\n".write(to: config.file("font-size"), atomically: true, encoding: .utf8)
        check(config.chatPlace == .window && config.fontSize == 13, "A settings file that says nothing useful counts as the default")
        try config.setChatPlace(.window)
        try config.setFontSize(13)
        check(ChatPlace.allCases.map(\.name) == ["This Window", "Terminal App"], "The setting offers this window and Apple's Terminal, by a name that no view of a chat has")
        let unset = config.signature
        check(config.fontFamily == TerminalFont.system && config.statusBar, "Without a settings file the terminal has the system's font and the status bar shows")
        try config.setFontFamily("Menlo")
        try config.setStatusBar(false)
        check(config.fontFamily == "Menlo" && !config.statusBar && Store(config.dir).fontFamily == "Menlo" && !Store(config.dir).statusBar
              && (try? String(contentsOf: config.file("font-family"), encoding: .utf8)) == "Menlo\n"
              && (try? String(contentsOf: config.file("status-bar"), encoding: .utf8)) == "off\n" && config.signature != unset,
              "The terminal's font and the status bar are kept in the settings folder, where a change is noticed")
        try "Men\u{1B}[31mlo\n".write(to: config.file("font-family"), atomically: true, encoding: .utf8)
        try "perhaps\n".write(to: config.file("status-bar"), atomically: true, encoding: .utf8)
        check(config.fontFamily == TerminalFont.system && config.statusBar, "A font name with control characters and a word that is not off count as the default")
        try config.setFontFamily("Bad\u{07}Name")
        check((try? String(contentsOf: config.file("font-family"), encoding: .utf8)) == "\n", "And no such name is written")
        try config.setFontFamily(TerminalFont.system)
        try config.setStatusBar(true)
        let untouched = config.signature
        check(config.menuBar, "Without a settings file the app has its item in the menu bar")
        try config.setMenuBar(false)
        check(!config.menuBar && !Store(config.dir).menuBar && config.signature != untouched
              && (try? String(contentsOf: config.file("menu-bar"), encoding: .utf8)) == "off\n", "The item can be switched off, and that is kept where a change is noticed")
        try config.setMenuBar(true)
        check(config.menuBar && (try? String(contentsOf: config.file("menu-bar"), encoding: .utf8)) == "on\n", "And on again")

        // What the status bar shows: one name a line, in its order.
        let everything: [StatusItem.Kind] = [.model, .effort, .context, .speed, .prefill, .modelMemory, .cpu, .gpu, .memory]
        check(StatusItem.Kind.allCases == everything && StatusItem.Kind.standard == everything
              && everything.map(\.rawValue) == ["model", "effort", "context", "speed", "prefill", "model-memory", "cpu", "gpu", "memory"]
              && everything.filter(\.load) == [.cpu, .gpu, .memory],
              "The status bar's facts have plain names for the settings file: the chat's first, then the Mac's")
        let beforeItems = config.signature
        check(!fm.fileExists(atPath: config.file("status-bar-items").path) && config.statusItems == everything,
              "Without the file the status bar shows everything, the Mac's load included")
        try config.setStatusItems([.gpu, .model, .context])
        check(config.statusItems == [.gpu, .model, .context] && Store(config.dir).statusItems == [.gpu, .model, .context]
              && (try? String(contentsOf: config.file("status-bar-items"), encoding: .utf8)) == "gpu\nmodel\ncontext\n"
              && config.signature != beforeItems,
              "The choice is kept as names, one a line and in their order, where a change is noticed")
        try "  cpu \r\nwarp-drive\nmodel\n\n# a note\ncpu\nMODEL\nmodel-memory\n".write(to: config.file("status-bar-items"), atomically: true, encoding: .utf8)
        check(config.statusItems == [.cpu, .model, .modelMemory],
              "A name the app does not know is passed over, and so is one that came before, blanks and all")
        try "".write(to: config.file("status-bar-items"), atomically: true, encoding: .utf8)
        check(config.statusItems.isEmpty && StatusItem.Kind.read("") == [] && StatusItem.Kind.written([]) == "",
              "An empty file shows nothing")
        try fm.removeItem(at: config.file("status-bar-items"))
        try fm.createDirectory(at: config.file("status-bar-items"), withIntermediateDirectories: false)
        check(config.statusItems == everything, "A file that cannot be read counts as none")
        try fm.removeItem(at: config.file("status-bar-items"))
        check(StatusItem.Kind.read(StatusItem.Kind.written(everything)) == everything
              && StatusItem.Kind.read(StatusItem.Kind.written([.memory, .cpu])) == [.memory, .cpu],
              "What is written reads back the same")
        typealias Kinds = [StatusItem.Kind]
        check(StatusItem.Kind.toggled(everything, .prefill, on: false) == everything.filter { $0 != .prefill }
              && StatusItem.Kind.toggled([.model, .speed, .gpu], .context, on: true) == [.model, .context, .speed, .gpu]
              && StatusItem.Kind.toggled([.speed, .gpu], .model, on: true) == [.model, .speed, .gpu]
              && StatusItem.Kind.toggled([.model, .context], .memory, on: true) == [.model, .context, .memory]
              && StatusItem.Kind.toggled([], .cpu, on: true) == [.cpu]
              && StatusItem.Kind.toggled([.model], .model, on: true) == [.model] && StatusItem.Kind.toggled([.model], .gpu, on: false) == [.model],
              "A fact that is turned on goes where it belongs in the bar's order, and the others keep theirs")
        check(StatusItem.Kind.toggled([.gpu, .model, .context], .cpu, on: true) == Kinds([.gpu, .model, .context, .cpu])
              && StatusItem.Kind.toggled([.gpu, .model, .context], .effort, on: true) == Kinds([.gpu, .model, .effort, .context]),
              "Also in an order of the owner's own, written into the file by hand")
        check(config.notifications && Store(config.dir).notifications, "Without a settings file a chat that waits shows a notification")
        try config.setNotifications(false)
        check(!config.notifications && !Store(config.dir).notifications
              && (try? String(contentsOf: config.file("notifications"), encoding: .utf8)) == "off\n", "Notifications can be switched off, and that is kept")
        try config.setNotifications(true)
        check(config.notifications && (try? String(contentsOf: config.file("notifications"), encoding: .utf8)) == "on\n", "And on again")

        // MARK: What a chat that waits says

        check(TerminalNote.text(title: "Claude", body: "Done") == "Done" && TerminalNote.text(title: "Claude\u{202E}", body: " \n") == "Claude"
              && TerminalNote.text(title: "", body: "") == "" && TerminalNote.text(title: "", body: String(repeating: "a", count: 500)).count == 160,
              "A notification's body is what it says, its title stands in for an empty body, and neither is longer than a line or two")
        check(TerminalNote.kitty(Array("i=1:p=body;Needs you\u{7}now\u{202E}".utf8)) == "Needs you now" && TerminalNote.kitty(Array("i=1;Title only".utf8)) == "Title only"
              && TerminalNote.kitty(Array("i=1:d=1:a=focus;".utf8)) == nil && TerminalNote.kitty(Array("i=1:e=1:p=body;aGk=".utf8)) == ""
              && TerminalNote.kitty(Array("i=1:p=close;gone".utf8)) == nil && TerminalNote.kitty(Array("no separator".utf8)) == nil
              && TerminalNote.kitty(Array("i=opentui-notifications:p=?;".utf8)) == nil,
              "Of a kitty notification the title and the body are text. Encoded parts and other parts are not shown")
        typealias Report = ChatActivity.Report
        check(ChatActivity.of([]) == nil && ChatActivity.of([Report(state: "idle")]) == .idle && ChatActivity.of([Report(state: "working")]) == .working
              && ChatActivity.of([Report(state: "done")]) == .done && ChatActivity.of([Report(state: "error")]) == .failed
              && ChatActivity.of([Report(state: "a-new-word")]) == nil, "A status report says idle, working, done or error, and an unknown word says nothing")
        check(ChatActivity.of([Report(state: "blocked", kind: "permission", message: "approve Bash: ls")])
                == .waiting(ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: ls"))
              && ChatActivity.call(kind: "question", message: "answer: Which?") == ChatCall(headline: "Claude Code has a question", text: "answer: Which?")
              && ChatActivity.call(kind: "auth", message: nil) == ChatCall(headline: "Claude Code needs you to sign in")
              && ChatActivity.call(kind: nil, message: "dialog open") == ChatCall(headline: "Claude Code is waiting for you", text: "dialog open")
              && ChatActivity.call(kind: "unheard-of", message: nil) == ChatCall(),
              "A blocked report names what Claude Code waits for, in its own words: a permission, a question, a sign-in, or just the person")
        check(ChatActivity.of([Report(state: "done"), Report(id: "agent/1", state: "working")]) == .working
              && ChatActivity.of([Report(state: "working"), Report(id: "agent/1", state: "blocked", kind: "question", message: "q")])
                == .waiting(ChatCall(headline: "Claude Code has a question", text: "q"))
              && ChatActivity.of([Report(id: "agent/1", state: "blocked", message: "inner"), Report(state: "blocked", kind: "auth")])
                == .waiting(ChatCall(headline: "Claude Code needs you to sign in"))
              && ChatActivity.of([Report(id: "agent/1", state: "done"), Report(state: "idle")]) == .idle,
              "With several reports a chat waits when any part waits, works when any part works, and is otherwise what the program itself says")
        check(ChatActivity.call(kind: "permission", message: "evil\u{202E}txt\nnext\u{7}") == ChatCall(headline: "Claude Code asks for permission", text: "eviltxt next")
              && ChatActivity.call(kind: "question", message: String(repeating: "é", count: 3000)).text.count == 160,
              "What a report says is untrusted: one plain line of limited length")
        check(ChatCall().plain && ChatCall().line == "Claude Code is waiting for you" && !ChatCall.done.plain && ChatCall.done.line == "Claude Code is done"
              && ChatCall(headline: "Heading", text: "Words").line == "Words" && !ChatCall(text: "Words").plain, "A call's one line is the program's words when it gave any")
        let wordy = ChatNotice(id: UUID(), project: "site", call: ChatCall(headline: "Claude Code has a question", text: "answer: Which?"), sound: true)
        let bare = ChatNotice(id: UUID(), project: "site", call: .done, sound: false)
        check(wordy.subtitle == "Claude Code has a question" && wordy.body == "answer: Which?" && bare.subtitle.isEmpty && bare.body == "Claude Code is done",
              "A notification is titled with the project. The program's words are its body under what happened, and without words what happened is the body")

        // MARK: A chat from New Chat to its end

        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var commands: [[String]] = [], quits = 0, bounces = 0, badges: [Int] = [], beeps = 0
        var notices: [ChatNotice] = [], withdrawn: [OpenChat.ID] = [], prepared = 0
        let active = Shared(true)
        // Where the checks keep what Claude Code would keep about a running chat, and the speeds oMLX would report.
        // Nothing is there until a check writes it.
        let records = root.appendingPathComponent("claude"), registry = records.appendingPathComponent("sessions")
        let transcripts = records.appendingPathComponent("projects")
        let pace = Shared<[String: Speed]>([:]), looks = Shared(0)
        let live = Shared<[String: Pace]?>(nil), inquiries = Shared(0)
        var watching = inert
        watching.pace = { _ in inquiries.update { $0 += 1 }; return live.get() }
        watching.session = { looks.update { $0 += 1 }; return LiveSession.facts(of: $0, registry: registry, root: transcripts) }
        watching.recent = { _ in pace.get() }
        // Claude Code's settings files that send a chat elsewhere, as the window would read them. None until a check says.
        let overrides = Shared<[ClaudeOverride]>([])
        watching.claudeSettings = { _ in overrides.get() }
        let picker = PickerState(store: config, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in result },
                                 services: watching, setup: setup)
        picker.quit = { quits += 1 }
        let terminals = picker.terminals
        terminals.effects = ChatEffects(active: { active.get() }, bounce: { bounces += 1 }, badge: { badges.append($0) }, bell: { _ in beeps += 1 },
                                        prepare: { prepared += 1 }, notify: { notices.append($0) }, withdraw: { withdrawn.append($0) })
        var rooms = 0
        terminals.makeRoom = { rooms += 1 }
        // What the chats ask about keeping the Mac awake, and whether macOS would agree.
        var holds: [Bool] = [], granted = true
        terminals.effects.awake = { holds.append($0); return $0 && granted }
        picker.catalog = result
        let first = try project("We'ird \"$HOME\" `id` š 名前", #"""
        printf '\033]0;Fixing the build\007'
        echo READY
        IFS= read -r line
        echo "GOT:$line"
        exit 7
        """#)
        picker.choose(first.path)
        picker.pickModel(large)
        await picker.settled()
        check(picker.chatPlace == .window && picker.can(.newChat) && !picker.can(.nextChat) && terminals.chats.isEmpty && terminals.quitQuestion == nil,
              "Before the first chat there is nothing to move between and nothing to ask about")
        // Looked at as soon as it is there: its program is started 0.4 seconds later, however long the rest of the launch takes.
        let firstLaunch = ContinuousClock.now
        picker.launch("new")
        _ = await until { !terminals.chats.isEmpty }
        guard let chat = terminals.chats.first else { fatalError("FAILED: no chat opened") }
        check(terminals.chats.count == 1 && terminals.shown === chat && chat.phase == .starting && chat.folder == first.path && chat.model == large
              && chat.name == first.lastPathComponent && chat.subtitle == "New chat" && chat.status == "Starting" && commands.isEmpty && quits == 0 && rooms == 1
              && picker.notice.isEmpty, "New Chat opens a chat in the window and shows it. Nothing goes to Terminal and the app stays")
        check(prepared == 1 && picker.notifications && terminals.notifies, "Opening a chat is when macOS is asked whether the app may notify")
        check(chat.view.suspendsRenderingWhenNotVisible && !chat.view.optionAsMetaKey && chat.view.optionAsMetaKeyForFunctionalKeys
              && chat.view.font.pointSize == 13 && chat.view.nativeBackgroundColor == TerminalTheme.color(terminals.theme.background),
              "The terminal draws only while it is visible, Option types characters, and Option with an arrow stays Meta")
        check(chat.view.minimumContrastRatio == 4.5, "Text in a colour that was picked for the other background is drawn so that it can be read")
        let gate = chat.view.terminalDelegate as? TerminalGate, clipboard = NSPasteboard.general.changeCount
        gate?.clipboardCopy(source: chat.view, content: Data("from a program in a chat".utf8))
        check(gate != nil && gate?.clipboardRead(source: chat.view) == nil && NSPasteboard.general.changeCount == clipboard,
              "What is printed in a chat can neither read the clipboard nor replace it")
        check(terminals.takeFocusRequest() && !terminals.takeFocusRequest(), "Starting a chat asks once for the keyboard to go to its terminal")
        let (window, container) = host(chat, in: terminals)
        let margin = TerminalContainer.margin
        check(chat.phase == .running && chat.view.superview === container && chat.status == "Running"
              && chat.view.frame == NSRect(x: margin.left, y: margin.bottom, width: 900 - margin.left - margin.right, height: 600 - margin.top - margin.bottom)
              && container.registeredDraggedTypes.contains(.fileURL),
              "The program starts once the terminal has its place and size in the window, inside a small margin")
        await picker.settled()
        let view = chat.view
        check(await until { screen(chat).contains("READY") && chat.title == "Fixing the build" } && chat.subtitle == "Fixing the build",
              "What the program prints is in the terminal, and the title it sets names the chat")
        let started = number(first, "pid")
        check(started != nil && started == view.process.shellPid, "The shell gives its place to the script, so the script is the terminal's own process")
        let given = (try? Data(contentsOf: first.appendingPathComponent("args"))).map { String(decoding: $0, as: UTF8.self) }
        check(given == ["--native", "new", first.path, large, "claude"].map { $0 + "\0" }.joined(),
              "The script gets its arguments byte for byte: spaces, quotes, a dollar, backticks and accents in the folder name")
        let received = Set(((try? String(contentsOf: first.appendingPathComponent("env"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        check(received.isSuperset(of: ["TERM=xterm-256color", "COLORTERM=truecolor", "TERM_PROGRAM=Shellstar", "TERM_PROGRAM_VERSION=0.4.0",
                                        "SHELLSTAR_EMBEDDED=1", "SHELLSTAR_KEEP=kept", "HOME=" + throwaway.path])
              && !received.contains { $0.hasPrefix("TERM_SESSION_ID=") || $0.hasPrefix("ITERM_SESSION_ID=") || $0.hasPrefix("KITTY_") || $0.hasPrefix("COLUMNS=") }
              && received.contains { $0.hasPrefix("LANG=") && $0.hasSuffix(".UTF-8") },
              "The program really has this terminal's environment and the throwaway home, and nothing of another terminal")
        check((try? String(contentsOf: first.appendingPathComponent("cwd"), encoding: .utf8))?.trimmingCharacters(in: .newlines)
              == (try? throwaway.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath),
              "The shell and the script start in the home folder, as in Terminal. Nothing of a project runs before the tool is there")

        // The window shows a project and then the chat again. SwiftUI would build a new container for it.
        picker.select(Project(path: first.path))
        container.release()
        check(terminals.shown == nil && terminals.chats.count == 1 && chat.view === view && view.superview == nil && chat.running,
              "Showing the project takes the terminal out of the window and leaves the chat running")
        picker.show(chat)
        // As SwiftUI builds it: a container without a size takes the terminal in, and gets its room afterwards.
        // The terminal's size in characters follows from its frame, and every change of it is a signal to the program.
        let placed = view.frame
        let again = TerminalContainer()
        again.show(chat, view: view, theme: terminals.theme)
        again.setFrameSize(NSSize(width: 900, height: 600))
        check(view.frame == placed && placed.width > 800 && view.superview === again,
              "A terminal that comes back keeps its size while its place grows around it: its program is not told of a size it never has")
        let second = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        second.isReleasedWhenClosed = false
        second.contentView = again
        check(view.frame == placed, "In a window of the same size it is where it was, as large as it was")
        again.setFrameSize(NSSize(width: 700, height: 500))
        check(view.frame == NSRect(x: margin.left, y: margin.bottom, width: 700 - margin.left - margin.right, height: 500 - margin.top - margin.bottom),
              "A window that changes its size changes the terminal's")
        again.setFrameSize(NSSize(width: 900, height: 600))
        check(view.frame == placed, "And back")
        check(terminals.shown === chat && chat.view === view && view.superview === again && number(first, "pid") == started
              && screen(chat).contains("READY") && view.process.shellPid == started,
              "Shown again, it is the same terminal with the same text and the same process")
        check(!terminals.awake && holds.isEmpty && !chat.wakeful && picker.enabled(.keepAwake) && !picker.checked(.keepAwake),
              "No chat keeps the Mac awake until it is told to")
        picker.perform(.keepAwake)
        check(chat.keepsAwake && chat.wakeful && terminals.awake && holds == [true] && picker.checked(.keepAwake),
              "Keep Mac Awake holds the Mac awake for the chat that is shown, and the menu marks it")
        view.send(txt: "hello š @[]{}\n")
        check(await until { screen(chat).contains("GOT:hello š @[]{}") }, "What is typed reaches the program, accents and brackets included")
        check(await until { chat.over } && chat.phase == .ended(7) && chat.outcome == "Claude Code stopped (exit code 7)"
              && chat.status == "Stopped" && !chat.attention && screen(chat).contains("GOT:hello") && terminals.chats.count == 1
              && terminals.quitQuestion == nil,
              "When the program ends the chat stays with its text, and says with which status it ended. Shown, it needs no mark")
        check(holds == [true, false] && !terminals.awake && chat.keepsAwake && !chat.wakeful && !picker.enabled(.keepAwake) && !picker.checked(.keepAwake),
              "When its program ends the Mac may sleep again, and the chat remembers what it was told")

        // MARK: Resume and New Chat under an ended chat

        try #"echo "AGAIN:$2"; IFS= read -r line; exit 0"#.write(to: first.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        let resumeAsked = ContinuousClock.now
        picker.resume(in: chat)
        let resumeCame = await until { chat.view !== view }, resumeTook = ContinuousClock.now - resumeAsked
        // It keeps the name its program gave it until the program names it again (QA round 3, M5: it said "Continued chat").
        check(terminals.chats.count == 1 && terminals.chats[0] === chat && chat.view !== view && chat.phase == .starting && chat.mode == .continue
              && chat.subtitle == "Fixing the build" && chat.topic == "Fixing the build" && chat.title.isEmpty && view.superview == nil,
              "Resume starts the folder's last chat in the same row, with a fresh terminal, under its name: \(chat.subtitle), \(chat.topic), \(chat.title), \(chat.phase), \(chat.mode), renewed \(resumeCame) after \(resumeTook), \(resumeAsked - firstLaunch) after the first start, "
              + "\(terminals.chats.count) chats, old view \(view.superview == nil ? "out" : "in"), \(picker.notice), pending \(picker.launchPending)")
        check(holds == [true, false, true] && chat.wakeful && terminals.awake, "Run again in the same row, it keeps the Mac awake again")
        await picker.settled()
        again.show(chat, view: chat.view, theme: terminals.theme)
        check(await until { screen(chat).contains("AGAIN:continue") } && chat.running && number(first, "pid") != started,
              "The resumed chat runs the script again with `continue`")
        chat.view.send(txt: "\n")
        check(await until { chat.phase == .ended(0) } && chat.outcome == "Chat ended", "A chat that ends with status 0 just says that it ended")
        let lastRun = chat.reports
        picker.restart(chat)
        await picker.settled()
        check(holds == [true, false, true, false, true] && chat.wakeful, "New Chat under it does the same")
        again.show(chat, view: chat.view, theme: terminals.theme)
        check(await until { screen(chat).contains("AGAIN:new") } && chat.mode == .new && terminals.chats.count == 1, "New Chat under an ended chat takes its place too")
        chat.conclude(ChatCall.turn(failed: true, reason: "late"), after: lastRun)
        check(chat.reports != lastRun && chat.trouble == nil && chat.call == nil,
              "How the last run's turn ended, read a moment late, is not said of the new run")

        // MARK: Closing

        picker.requestClose(chat)
        check(picker.closeRequest == chat.id && terminals.chats.count == 1 && chat.running, "Closing a running chat asks first")
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                      characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!
        check(!picker.key(escape) && picker.closeRequest == chat.id, "The question answers to Return and Escape itself")
        let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                    characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125)!
        let chosenBefore = picker.path
        check(!picker.key(down) && picker.path == chosenBefore && Command.allCases.allSatisfy { !picker.enabled($0) },
              "While the question is open, the arrow keys and every command of the menu wait for the answer")
        picker.cancelClose()
        check(picker.closeRequest == nil && chat.running && terminals.chats.count == 1 && picker.enabled(.settings) && picker.enabled(.close),
              "Cancel leaves the chat running, and the commands are back")
        let leaderOfFirst = number(first, "pid")
        picker.requestClose(chat)
        picker.confirmClose()
        check(terminals.chats.isEmpty && terminals.shown == nil && picker.closeRequest == nil && chat.view.superview == nil && picker.path == first.path,
              "After a yes the chat is gone from the window, and its project is shown")
        check(holds.last == false && holds.count == 6 && !terminals.awake, "A closed chat keeps the Mac awake no longer")
        await terminals.closeAll()
        check(gone(leaderOfFirst) && !terminals.busy, "The closed chat's program has ended")
        second.close()
        window.close()

        // MARK: No process outlives its chat

        let stubborn = try project("Stubborn", #"""
        trap '' HUP TERM
        ( trap '' HUP TERM; exec sleep 300 ) &
        echo $! > "$3/grandchild"
        echo STUBBORN
        # For ever, as far as a check can tell. Should a run be killed, it still ends by itself.
        while [ $SECONDS -lt 900 ]; do sleep 1; done
        """#)
        let detached = try project("Detached", #"""
        /usr/bin/python3 -c 'import os,sys,time; os.setsid(); open(sys.argv[1],"w").write(str(os.getpid())); time.sleep(300)' "$3/detached" &
        while [ ! -s "$3/detached" ]; do sleep 0.1; done
        echo WRITTEN
        sleep 300
        """#)
        // What it leaves ignores the hang-up from its first moment: macOS sends one to the group as the shell exits, which
        // on a busy Mac can be before a subshell has had its turn to say so.
        let leaving = try project("Leaving", #"""
        trap '' HUP
        sleep 300 &
        echo $! > "$3/left"
        echo LEAVING
        exit 0
        """#)
        func open(_ folder: URL, _ model: String = large, _ mode: ChatMode = .new) throws -> OpenChat {
            let chat = terminals.open(try ChatLaunch.make(mode: mode, path: folder.path, model: model, setup: setup), mode: mode, model: model)
            // As the window does with one it launches.
            picker.network.set(chat.id, NetSwitches())
            chat.begin()
            return chat
        }
        let hard = try open(stubborn), free = try open(detached), left = try open(leaving)
        check(await until { screen(hard).contains("STUBBORN") && screen(free).contains("WRITTEN") && left.phase == .ended(0) }
              && terminals.chats.count == 3 && terminals.live.count == 2 && terminals.quitQuestion == "Quit and end 2 running chats?",
              "Three chats at once, two of them running, and quitting would ask about those two")
        // On a busy Mac a process can still be on its way out, or to its file.
        _ = await until { number(stubborn, "grandchild") != nil && number(leaving, "left") != nil && gone(number(leaving, "pid")) }
        let doomed = [number(stubborn, "pid"), number(stubborn, "grandchild"), number(detached, "pid"), number(detached, "detached"), number(leaving, "left")]
        check(doomed.allSatisfy { $0 != nil && !gone($0) } && gone(number(leaving, "pid")),
              "A shell that ignores SIGHUP and SIGTERM, its grandchild, a process in a session of its own and one left behind by an ended chat are all running")
        picker.requestClose(left)
        check(terminals.chats.count == 2 && picker.closeRequest == nil, "An ended chat closes without a question")
        check(await until(.seconds(5)) { gone(number(leaving, "left")) }, "Closing an ended chat ends what it left running")
        let clock = ContinuousClock(), before = clock.now
        await terminals.closeAll()
        let took = clock.now - before
        check(doomed.allSatisfy(gone) && terminals.chats.isEmpty && !terminals.busy && took >= .seconds(1.9) && took < .seconds(4),
              "Quitting ends every process of every chat: it asks for two seconds, then no longer asks")
        check(terminals.quitQuestion == nil, "With no chat left there is nothing to ask before quitting")

        // Neither run is in a window, so each starts by itself after its 0.4 seconds.
        let hasty = try project("Hasty", "exit 0")
        func hastyRun() throws -> ChatLaunch { try ChatLaunch.make(mode: .new, path: hasty.path, model: large, setup: setup) }
        let twice = terminals.open(try hastyRun(), mode: .new, model: large)
        picker.network.set(twice.id, NetSwitches())
        try? await Task.sleep(for: .milliseconds(200))
        let rerun = Date()
        terminals.restart(twice, try hastyRun(), mode: .new, model: large)
        _ = await until { twice.over }
        let waitedOut = twice.began.map { $0.timeIntervalSince(rerun) } ?? 0
        check(waitedOut > 0.35, "A run that takes the row of one just begun has its own time to be shown, and is not started by the other's: \(waitedOut) s")
        picker.requestClose(twice)

        // A process that takes no word for it starts another one while its chat is being closed, after the shell
        // has gone. The new one is in a session of its own, so neither the shell's group nor its session names it.
        let spawning = try project("Spawning", #"""
        ( trap '' HUP TERM
          echo ready > "$3/ready"
          while kill -0 $$ 2>/dev/null; do sleep 0.05; done
          sleep 0.3
          /usr/bin/python3 -c 'import os,sys,time; os.setsid(); open(sys.argv[1],"w").write(str(os.getpid())); time.sleep(300)' "$3/late" &
          exec sleep 300 ) &
        echo $! > "$3/worker"
        # Not before it ignores the hang-up that the closing chat sends: on a busy Mac it has its first turn late.
        while [ ! -s "$3/ready" ]; do sleep 0.05; done
        echo SPAWNING
        exec sleep 300
        """#)
        let spawner = try open(spawning)
        check(await until { screen(spawner).contains("SPAWNING") } && !gone(number(spawning, "worker")) && number(spawning, "late") == nil,
              "A chat whose helper waits for the shell to go before it starts one more process")
        let closedFrom = clock.now
        await terminals.closeAll()
        let helped = number(spawning, "late")
        check(helped != nil, "The helper started one more process while its chat was being closed, which took \(clock.now - closedFrom)")
        check(gone(helped) && gone(number(spawning, "worker")) && terminals.chats.isEmpty,
              "What is started while a chat is closing is ended with it, also after the shell that named the chat's processes has gone")

        // A program that goes on printing while it is told to end, and takes no word for it. macOS holds a
        // process that exits with output unread for as long as the other end of its terminal is open, where
        // no signal reaches it. Nothing here keeps the chat or its terminal view once the chat is closed.
        let flooding = try project("Flooding", #"""
        trap '' HUP TERM
        while [ $SECONDS -lt 900 ]; do echo 'a line that nobody is going to read any more ...............................'; done
        """#)
        let pouring = try project("Pouring", #"""
        trap '' HUP TERM
        yes 'the tool prints, and the script only waits for it ...............................' &
        echo $! > "$3/tool"
        wait
        """#)
        let ptys = masters()
        func flood(_ folder: URL, _ word: String) async throws -> Bool {
            let chat = try open(folder)
            let printed = await until { screen(chat).contains(word) }
            let held = masters()
            terminals.close(chat)
            return printed && held > ptys
        }
        let alone = try await flood(flooding, "nobody"), waited = try await flood(pouring, "the tool prints")
        let writers = [number(flooding, "pid"), number(pouring, "pid"), number(pouring, "tool")]
        check(alone && waited && writers.allSatisfy { $0 != nil && !gone($0) } && terminals.chats.isEmpty,
              "Two chats print without end, ignore SIGHUP and SIGTERM, and are closed while they print")
        let flooded = ContinuousClock().now
        check(await until(.seconds(6)) { writers.allSatisfy(gone) } && ContinuousClock().now - flooded < .seconds(3.5),
              "Both are gone soon after the two seconds, with what they printed last still unread")
        check(await until(.seconds(4)) { masters() == ptys && !terminals.busy }, "Their pseudo-terminals are closed, and nothing is still being ended")

        // A chat can be closed in the moment after its shell has ended and been collected, before the word of that
        // has come. The shell then no longer stands for its group and its session, and what they hold is ended as
        // what it left behind. Here a process in a session of its own plays that shell, and ends when it is told.
        let orphanage = root.appendingPathComponent("orphanage")
        try fm.createDirectory(at: orphanage, withIntermediateDirectories: true)
        let keeper = Process()
        keeper.executableURL = URL(fileURLWithPath: "/bin/sh")
        keeper.arguments = ["-c", #"""
        /usr/bin/python3 -c 'import os, subprocess, sys, time
        os.setsid()
        child = subprocess.Popen(["/bin/sleep", "300"])
        open(sys.argv[1] + "/pids", "w").write("%d %d" % (os.getpid(), child.pid))
        limit = time.time() + 20
        while not os.path.exists(sys.argv[1] + "/go") and time.time() < limit: time.sleep(0.02)' "$1" &
        wait
        """#, "sh", orphanage.path]
        keeper.standardInput = FileHandle.nullDevice
        keeper.standardOutput = FileHandle.nullDevice
        keeper.standardError = FileHandle.nullDevice
        try keeper.run()
        func pair() -> [pid_t] {
            ((try? String(contentsOf: orphanage.appendingPathComponent("pids"), encoding: .utf8)) ?? "").split(separator: " ").compactMap { pid_t($0) }
        }
        check(await until { pair().count == 2 }, "A process in a session of its own has started another")
        guard let head = ProcessTree.entry(pair()[0]) else { fatalError("FAILED: The head of the session is listed") }
        let whole = ProcessTree.targets(for: head)
        check(whole.leaders == [head] && whole.leftovers.isEmpty && !gone(pair()[1]), "While the head of a session runs, the head is what gets ended")
        fm.createFile(atPath: orphanage.appendingPathComponent("go").path, contents: nil)
        check(await until { !keeper.isRunning } && ProcessTree.entry(head.pid) == nil && !gone(pair()[1]),
              "The head ends and is collected, and what it started is still running")
        let orphaned = ProcessTree.targets(for: head)
        check(orphaned.leaders.isEmpty && orphaned.leftovers.map(\.pid) == [pair()[1]], "Then what its session still holds is taken instead")
        check(await ProcessTree.end(orphaned).isEmpty && gone(pair()[1]), "And that is ended")

        // MARK: A program that is killed puts nothing back

        let csi = "\u{1B}["
        check(TerminalReset.sequence(alternate: false) == csi + "?2026l" + csi + "<99u" + TerminalReset.modes.map { csi + "?\($0)l" }.joined() + csi + "?25h"
              && TerminalReset.sequence(alternate: true).hasPrefix(csi + "?2026l" + csi + "<99u" + csi + "?1049l" + csi + "<99u" + csi + "?9l")
              && TerminalReset.modes.contains(1000) && TerminalReset.modes.contains(1006) && TerminalReset.modes.contains(2004),
              "Putting a terminal back closes a held display, leaves the other screen, clears the keyboard protocol on both, and ends mouse reports and bracketed paste")
        // What the sequence does to a terminal is asked of the terminal itself, by a program that still runs.
        // SwiftTerm reports the other screen as mode 47, and knows no answer for 1049.
        let asking = try project("Asking", #"""
        echo READY
        while IFS= read -r cmd; do
          case "$cmd" in
            on) printf '\033[?1049h\033[2J\033[H\033[>1u\033[?2004h\033[?1000h\033[?1006h\033[?25l\033[?2026h' ;;
            ask)
              stty -icanon -echo min 0 time 20
              for mode in 25 2026 47 2004 1000; do
                printf '\033[?%s$p' "$mode"
                printf 'mode%s\n' "$(dd bs=64 count=1 2>/dev/null | tr -d '\033')"
              done
              printf '\033[?u'
              printf 'keys%s\n' "$(dd bs=64 count=1 2>/dev/null | tr -d '\033')"
              stty icanon echo
              echo ASKED ;;
          esac
        done
        """#)
        let asked = try open(asking)
        check(await until { screen(asked).contains("READY") }, "One more chat is running")
        asked.view.send(txt: "on\nask\n")
        check(await until { screen(asked).contains("ASKED") }
              && ["mode[?25;2$y", "mode[?2026;1$y", "mode[?47;1$y", "mode[?2004;1$y", "mode[?1000;1$y", "keys[?1u"].allSatisfy(screen(asked).contains),
              "A program takes the other screen, the mouse and the keyboard protocol, hides the cursor and holds the display, and the terminal says so")
        asked.view.feed(text: TerminalReset.sequence(alternate: true))
        asked.view.send(txt: "ask\n")
        check(await until { screen(asked).contains("ASKED") }
              && ["READY", "mode[?25;1$y", "mode[?2026;2$y", "mode[?47;2$y", "mode[?2004;2$y", "mode[?1000;2$y", "keys[?0u"].allSatisfy(screen(asked).contains),
              "After the sequence the terminal answers that all of it is off, from its first screen")
        picker.requestClose(asked)
        picker.confirmClose()

        let untidy = try project("Untidy", #"""
        seq 1 300
        echo BEFORE-THE-SCREEN
        IFS= read -r go
        printf '\033[?1049h\033[2J\033[HINSIDE-THE-SCREEN\033[>1u\033[?2004h\033[?1004h\033[?1000h\033[?1006h\033[?25l\033[?2026h'
        IFS= read -r never
        """#)
        let mess = try open(untidy)
        /// A letter for each thing that is on: the other screen, mouse reports, the keyboard protocol, bracketed paste, focus reports.
        func taken() -> String {
            guard let state = mess.view.terminalInputStateSnapshot() else { return "?" }
            let mouse = state.mouseMode != .off, keys = !state.keyboardEnhancementFlags.isEmpty
            return (state.isAlternateBuffer ? "A" : "") + (mouse ? "M" : "") + (keys ? "K" : "") + (state.bracketedPasteMode ? "P" : "")
                + (state.focusReportingEnabled ? "F" : "")
        }
        check(await until { screen(mess).contains("BEFORE-THE-SCREEN") } && taken().isEmpty,
              "A terminal starts on its first screen, with nothing asked of the mouse or the keyboard")
        mess.view.send(txt: "go\n")
        check(await until { taken() == "AMKPF" && screen(mess).contains("INSIDE-THE-SCREEN") } && !screen(mess).contains("BEFORE-THE-SCREEN"),
              "This program takes the other screen as well, and all the rest")
        if let pid = number(untidy, "pid"), pid > 1 { kill(pid, SIGKILL) }
        check(await until { mess.over } && mess.phase == .ended(nil) && mess.outcome == "Claude Code stopped (ended by a signal)", "It is killed, and the chat says so")
        check(taken().isEmpty && screen(mess).contains("BEFORE-THE-SCREEN") && screen(mess).contains("\n150") && !screen(mess).contains("INSIDE-THE-SCREEN"),
              "The terminal is put back for reading: the first screen with all that was printed, and a mouse that selects text")
        picker.requestClose(mess)

        // MARK: Attention

        let quiet = try project("Quiet", console), loud = try project("Loud", console)
        let shownChat = try open(quiet), other = try open(loud)
        check(await until { screen(shownChat).contains("READY") && screen(other).contains("READY") }, "Two more chats are running")
        picker.show(shownChat)
        bounces = 0; badges = []; beeps = 0; notices = []; withdrawn = []
        shownChat.view.send(txt: "bell\n")
        check(await until { screen(shownChat).contains("did:bell") && beeps == 1 } && !shownChat.attention && bounces == 0 && terminals.attention == 0
              && notices.isEmpty, "A bell in the chat that is shown, in the active app, only sounds")
        // A program that only rings the bell never says that it stopped waiting.
        picker.show(other)
        check(shownChat.attention && shownChat.call == ChatCall() && shownChat.status == "Needs attention" && terminals.attention == 1 && badges.last == 1
              && bounces == 0 && beeps == 1 && notices.isEmpty,
              "Left for another chat with nothing typed in it since, it is marked and counted on the badge, without a sound, a bounce or a notification")
        picker.show(shownChat)
        picker.show(other)
        check(!shownChat.attention && badges.last == 0, "Seen and left again, it is not marked twice for one bell")
        picker.show(shownChat)
        shownChat.view.send(txt: "n9\n")
        check(await until { shownChat.waiting == ChatCall(text: "Build finished") } && !shownChat.attention && notices.isEmpty,
              "A notification in the chat that is shown is heard as a bell is")
        let returnKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        check(!terminals.intercept(returnKey, responder: shownChat.view) && shownChat.waiting == nil, "Return in its terminal answers it, and stays the program's")
        picker.show(other)
        check(!shownChat.attention && badges.last == 0 && bounces == 0 && notices.isEmpty, "Answered before it is left, it gets no mark")
        picker.show(shownChat)
        withdrawn = []
        other.view.send(txt: "bell\n")
        check(await until { other.attention } && other.status == "Needs attention" && bounces == 1 && badges.last == 1 && terminals.attention == 1 && beeps == 2,
              "A bell in a chat that is not shown marks it, bounces the Dock icon once and counts on the badge")
        check(notices == [ChatNotice(id: other.id, project: other.name, call: ChatCall(), sound: false)] && notices[0].body == "Claude Code is waiting for you"
              && other.subtitle == "Claude Code is waiting for you", "It is notified about, silently because the bell rang, and its row says that it waits")
        other.view.send(txt: "bell\nn9\n")
        check(await until { screen(other).contains("did:n9") && notices.count == 2 } && bounces == 1 && badges.last == 1, "More of the same from a marked chat does not bounce again")
        check(notices.last == ChatNotice(id: other.id, project: other.name, call: ChatCall(text: "Build finished"), sound: false)
              && other.subtitle == "Build finished" && withdrawn.isEmpty,
              "Words that come after the bell take the notification's place without a second sound, and a second bell changes nothing")
        picker.show(other)
        check(!other.attention && terminals.attention == 0 && badges.last == 0 && other.status == "Running", "Showing the chat clears the mark and the badge")
        check(withdrawn == [other.id] && other.call == nil && other.subtitle == "New chat", "Its notification is taken back, and its row says again what the chat is")
        for (word, escape) in [("n9", "OSC 9"), ("n99", "OSC 99"), ("n777", "OSC 777")] {
            picker.show(other)
            shownChat.view.send(txt: word + "\n")
            check(await until { shownChat.attention } && badges.last == 1, "A notification escape (\(escape)) marks a chat that is not shown")
            picker.show(shownChat)
        }
        active.update { $0 = false }
        bounces = 0
        // SwiftTerm passes on one bell in a tenth of a second, and this chat rang a moment ago.
        try await Task.sleep(for: .milliseconds(150))
        shownChat.view.send(txt: "bell\n")
        check(await until { shownChat.attention } && bounces == 1 && badges.last == 1, "With the app in the background, the shown chat is marked as well")
        active.update { $0 = true }
        terminals.seen()
        check(!shownChat.attention && badges.last == 0, "Coming back to the app clears the mark of the chat that is shown")

        // MARK: What Claude Code says it is doing

        bounces = 0; notices = []; withdrawn = []
        check(shownChat.activity == nil && shownChat.status == "Running", "A program that reports nothing about itself is simply running")
        shownChat.view.send(txt: "s-work\n")
        check(await until { shownChat.activity == .working } && shownChat.status == "Working" && !shownChat.attention && notices.isEmpty,
              "A chat whose program says that it works is shown as working")
        shownChat.view.send(txt: "s-ask\n")
        check(await until { shownChat.activity == .waiting(ChatCall(headline: "Claude Code has a question", text: "answer: Which colour?")) }
              && !shownChat.attention && notices.isEmpty && bounces == 0,
              "A question in the chat that is shown, in the active app, needs no mark: the person is looking at it")
        let colourQuestion = ChatCall(headline: "Claude Code has a question", text: "answer: Which colour?")
        check(shownChat.waiting == colourQuestion && shownChat.status == "Waiting" && MenuBarItem.detail(shownChat) == "Waiting · New chat"
              && MenuBarItem.symbol(shownChat) == "circle.fill", "Its row and the menu bar say that it waits")
        picker.show(other)
        check(shownChat.attention && shownChat.call == colourQuestion && shownChat.subtitle == "answer: Which colour?" && shownChat.status == "Needs attention"
              && MenuBarItem.detail(shownChat) == "Needs attention · answer: Which colour?" && MenuBarItem.symbol(shownChat) == "bell.badge.fill"
              && terminals.attention == 1 && badges.last == 1 && bounces == 0 && notices.isEmpty,
              "Left for another chat while it still asks, it is marked with the question and counted on the badge, without a sound, a bounce or a notification")
        picker.show(shownChat)
        picker.show(other)
        check(shownChat.attention && badges.last == 1 && bounces == 0 && notices.isEmpty,
              "Seen and left again, it is marked again: its program says that it still waits")
        picker.show(shownChat)
        active.update { $0 = false }
        terminals.away()
        check(shownChat.attention && badges.last == 1 && bounces == 0 && notices.isEmpty,
              "So it is when the app goes to the background or the window closes with the chat shown: the Dock icon counts it")
        active.update { $0 = true }
        terminals.seen()
        check(!shownChat.attention && badges.last == 0, "Back in the app, the mark goes")
        shownChat.view.send(txt: "s-work\n")
        check(await until { shownChat.activity == .working } && shownChat.waiting == nil, "The question is answered, and the program works")
        picker.show(other)
        check(!shownChat.attention && badges.last == 0, "Answered before it is left, it gets no mark")
        picker.show(shownChat)
        shownChat.view.send(txt: "s-idle\n")
        check(await until { shownChat.activity == .idle }, "It is idle again")
        withdrawn = []
        other.view.send(txt: "s-work\ns-permit\n")
        let permission = ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: echo hi")
        check(await until { other.attention } && other.call == permission && other.subtitle == "approve Bash: echo hi" && other.status == "Needs attention"
              && bounces == 1 && badges.last == 1, "A chat that is not shown and asks for permission is marked at once, and its row says for what")
        check(notices == [ChatNotice(id: other.id, project: other.name, call: permission, sound: true)]
              && notices[0].subtitle == "Claude Code asks for permission" && notices[0].body == "approve Bash: echo hi",
              "The notification is titled with the project and says what Claude Code asks, in its own words")
        other.view.send(txt: "s-work\n")
        check(await until { !other.attention } && other.call == nil && withdrawn == [other.id] && badges.last == 0 && other.status == "Working",
              "When Claude Code goes back to work by itself, nothing waits any more: the mark and the notification go")
        other.view.send(txt: "s-done\n")
        check(await until { other.attention } && other.call == .done && other.activity == .done && bounces == 2
              && notices.last == ChatNotice(id: other.id, project: other.name, call: .done, sound: true) && notices.last?.body == "Claude Code is done",
              "Finishing while nobody looks is told as well")
        check(SidebarMood.of(other) == .done && SidebarMood.of(shownChat) == .running,
              "Its mark in the sidebar is the blue check of a turn that finished while another chat was shown")
        picker.show(other)
        check(!other.attention && withdrawn == [other.id, other.id], "Looking at the chat takes that back")
        let told = notices.count
        shownChat.view.send(txt: "s-idle\ns-done\n")
        check(await until { screen(shownChat).contains("did:s-done") && shownChat.activity == .done } && !shownChat.attention && notices.count == told,
              "Done without work before it is nothing new")
        picker.setNotifications(false)
        await picker.settled()
        shownChat.view.send(txt: "s-work\ns-ask\n")
        check(await until { shownChat.attention } && notices.count == told && badges.last == 1 && !picker.notifications && !config.notifications
              && shownChat.subtitle == "answer: Which colour?",
              "With notifications switched off a chat that waits is still marked and counted, and no notification is shown")
        picker.setNotifications(true)
        await picker.settled()
        shownChat.view.send(txt: "s-permit\n")
        check(await until { notices.count == told + 1 } && notices.last == ChatNotice(id: shownChat.id, project: shownChat.name, call: permission, sound: false)
              && picker.notifications && config.notifications, "Switched on again, the next thing it says is notified, quietly because it was waiting already")
        picker.setNotifications(false)
        check(withdrawn.last == shownChat.id && shownChat.attention, "Switching notifications off takes back the ones that are showing, and leaves the marks")
        picker.setNotifications(true)
        await picker.settled()
        picker.show(shownChat)
        check(!shownChat.attention && badges.last == 0, "Shown again, it is clear")
        shownChat.view.send(txt: "s-idle\n")
        other.view.send(txt: "s-idle\n")
        check(await until { shownChat.activity == .idle && other.activity == .idle }, "Both chats are idle again")

        // MARK: A chat that stops by itself

        bounces = 0; notices = []; withdrawn = []
        let turn = Shared<TurnEnd>(.failed("The prompt is too long for this Mac's memory")), turnReads = Shared(0)
        let mine = other.folder
        terminals.turnEnd = { _, folder, _ in turnReads.update { $0 += 1 }; return folder == mine ? turn.get() : .unknown }
        // One report at a time: SwiftTerm may pass on only the last of several that arrive together.
        func report(_ chat: OpenChat, _ word: String, _ state: ChatActivity) async -> Bool {
            chat.view.send(txt: word + "\n")
            return await until { chat.activity == state }
        }
        check(await report(other, "s-work", .working), "It works")
        other.view.send(txt: "s-done\n")
        let refused = ChatCall.stopped("The prompt is too long for this Mac's memory")
        check(await until { other.attention } && other.call == refused && other.stopped && other.status == "Stopped"
              && other.subtitle == "The prompt is too long for this Mac's memory" && bounces == 1 && badges.last == 1,
              "A turn that oMLX refused is not done: the chat is marked as stopped, counted on the badge, and its row says why")
        check(notices == [ChatNotice(id: other.id, project: other.name, call: refused, sound: true)]
              && notices[0].subtitle == "Claude Code stopped" && notices[0].body == "The prompt is too long for this Mac's memory",
              "Its notification says that it stopped and why, with a sound, as a chat that waits gets")
        check(MenuBarItem.symbol(other) == "exclamationmark.circle.fill" && MenuBarItem.detail(other) == "Stopped · The prompt is too long for this Mac's memory",
              "The menu bar marks it as the row does")
        picker.show(other)
        check(!other.attention && other.stopped && other.status == "Stopped" && withdrawn == [other.id]
              && other.subtitle == "The prompt is too long for this Mac's memory"
              && MenuBarItem.symbol(other) == "exclamationmark.circle" && MenuBarItem.detail(other) == "Stopped · The prompt is too long for this Mac's memory",
              "Looking at it clears the mark, the badge and the notification, as for a wait. While the bar over it says why, its row and the menu bar still do, hollow")
        other.dismissTrouble()
        check(!other.stopped && other.status == "Running" && MenuBarItem.symbol(other) == "circle.fill", "Once the bar is put away the chat simply runs")
        picker.show(shownChat)
        turn.set(.unknown)
        let reads = turnReads.get()
        check(await report(other, "s-work", .working), "It works again")
        other.view.send(txt: "s-error\n")
        check(await until { other.attention } && other.call == .failed && other.subtitle == "Claude Code stopped with an error"
              && turnReads.get() == reads + 2 && notices.last?.body == "Claude Code stopped with an error" && notices.last?.sound == true,
              "Claude Code's own word that a turn failed is a stop as well. With nothing in the transcript yet it is looked for once more")
        other.view.send(txt: "s-work\n")
        check(await until { !other.attention }, "Back at work, it is clear again")
        turn.set(.failed("Internal server error (500)"))
        let heard = notices.count
        let finished = await report(other, "s-done", .done), working = await report(other, "s-work", .working)
        check(finished && working, "Done, and at once at work again")
        try await Task.sleep(for: .milliseconds(900))
        check(!other.attention && notices.count == heard && other.activity == .working,
              "A turn's end followed at once by more work is not told: the program has said something since")
        turn.set(.replied)
        other.view.send(txt: "s-done\n")
        check(await until { other.attention } && other.call == .done && !other.stopped && other.status == "Needs attention",
              "A turn whose newest record is a reply is done, as before")
        picker.show(other)
        picker.show(shownChat)
        other.view.send(txt: "s-idle\n")
        check(await until { other.activity == .idle } && !other.attention, "It is idle and clear again")
        terminals.turnEnd = watching.turnEnd

        // MARK: What helps a chat whose turn stopped

        let recovering = try project("Recovering", console)
        let sick = try open(recovering)
        check(await until { screen(sick).contains("READY") }, "A chat whose turns will stop")
        picker.show(shownChat)
        terminals.turnEnd = { _, folder, _ in folder == recovering.path ? .failed(TurnError.memoryExceeded) : .unknown }
        /// A turn that oMLX's memory guard refuses.
        func stall() async -> Bool {
            guard await report(sick, "s-work", .working) else { return false }
            sick.view.send(txt: "s-done\n")
            return await until { sick.trouble != nil }
        }
        check(sick.trouble == nil && !sick.compacts && !picker.resumesElsewhere(sick), "A chat that runs well offers nothing of the sort")
        check(await stall() && sick.trouble == ChatCall.stopped(TurnError.memoryExceeded) && sick.running && sick.compacts && sick.attention
              && picker.resumesElsewhere(sick),
              "A turn that oMLX's memory guard refused leaves the program running, and the bar over its terminal offers Compact and another model")
        picker.show(sick)
        check(!sick.attention && sick.trouble != nil, "Looking at the chat clears its mark. The bar stays until it has helped")
        _ = terminals.takeFocusRequest()
        picker.compact(sick)
        check(sick.trouble == nil && !sick.compacts && terminals.takeFocusRequest() && !sick.compact(),
              "Compact puts the bar away and gives the chat the keyboard. A second one types nothing")
        sick.view.send(txt: "\n")
        check(await until { screen(sick).contains("did:/compact") }, "It typed /compact into the program's input, for Return to send")
        check(await stall(), "The next turn stops as well")
        check(await report(sick, "s-work", .working) && sick.trouble == nil, "A program that is at work again by itself has got past the stop, and the bar goes")
        check(await stall(), "And another")
        sick.dismissTrouble()
        check(sick.trouble == nil && sick.running && !sick.compacts, "Put away, the bar goes and the chat runs on")
        check(await stall(), "Once more")
        let sickLeader = number(recovering, "pid")
        picker.resumeElsewhere(sick)
        check(picker.screen == .models && picker.pendingLaunch && picker.path == recovering.path && sick.running && sick.trouble != nil,
              "Resume with Another Model opens the model sheet for the chat's project, and the chat runs on meanwhile")
        picker.pickModel(medium)
        await picker.settled()
        check(terminals.chats.count(where: { $0 === sick }) == 1 && sick.model == medium && sick.mode == .continue && sick.trouble == nil
              && terminals.shown === sick && picker.saved[recovering.path] == medium,
              "The model chosen there is saved for the project, and the conversation goes on with it in the chat's own row")
        check(await until { sick.running && screen(sick).contains("READY") && number(recovering, "pid") != sickLeader } && gone(sickLeader),
              "The program that ran in it has ended, and a new one runs")
        let goneOn = (try? Data(contentsOf: recovering.appendingPathComponent("args"))).map { String(decoding: $0, as: UTF8.self) }
        check(goneOn == ["--native", "continue", recovering.path, medium, "claude"].map { $0 + "\0" }.joined(),
              "It goes on with the folder's newest conversation, as Resume does when the chat's own is not known")
        picker.requestClose(sick)
        picker.confirmClose()
        terminals.turnEnd = watching.turnEnd
        picker.choose(first.path)
        await picker.settled()
        picker.show(shownChat)

        // A program that quits with an error, or that something kills, while nobody looks.
        let failing = try project("Failing", console), struck = try project("Struck", console)
        let stopping = try open(failing), striking = try open(struck)
        check(await until { screen(stopping).contains("READY") && screen(striking).contains("READY") }, "Two chats that will stop")
        picker.show(shownChat)
        bounces = 0; notices = []; withdrawn = []
        let quit3 = ChatCall(headline: "Claude Code stopped (exit code 3)", stopped: true)
        stopping.view.send(txt: "x-3\n")
        check(await until { stopping.over } && stopping.phase == .ended(3) && stopping.attention && stopping.stopped && stopping.status == "Stopped"
              && stopping.subtitle == "Claude Code stopped (exit code 3)" && bounces == 1 && badges.last == 1
              && notices == [ChatNotice(id: stopping.id, project: stopping.name, call: quit3, sound: true)]
              && notices[0].subtitle.isEmpty && notices[0].body == "Claude Code stopped (exit code 3)",
              "A program that quits with an error is told as a waiting chat is: mark, badge, Dock, sound and notification")
        check(MenuBarItem.symbol(stopping) == "exclamationmark.circle.fill" && stopping.outcome == "Claude Code stopped (exit code 3)",
              "The menu bar marks it, and the bar under it says what happened")
        picker.show(stopping)
        check(!stopping.attention && stopping.status == "Stopped" && MenuBarItem.symbol(stopping) == "exclamationmark.circle" && badges.last == 0,
              "Once looked at it is no longer counted, and its row still says that it stopped")
        picker.show(shownChat)
        if let pid = number(struck, "pid"), pid > 1 { kill(pid, SIGKILL) }
        check(await until { striking.over } && striking.phase == .ended(nil) && striking.attention && striking.subtitle == "Claude Code stopped (ended by a signal)"
              && notices.last?.body == "Claude Code stopped (ended by a signal)" && badges.last == 1,
              "A program that something else killed is told about too")
        picker.show(striking)

        // The person's own ends tell nobody: Ctrl+C in the chat, Close, and the app on its way out.
        let typing = try project("Typing", console), shutting = try project("Shutting", console), going = try project("Going", console)
        let interrupted = try open(typing), shut = try open(shutting), departing = try open(going)
        check(await until { [interrupted, shut, departing].allSatisfy { screen($0).contains("READY") } }, "Three chats that the person ends")
        picker.show(shownChat)
        let quietly = notices.count, counted = badges.count
        interrupted.view.send(txt: "x-130\n")
        check(await until { interrupted.over } && interrupted.phase == .ended(130) && !interrupted.attention && interrupted.status == "Ended",
              "Ctrl+C that ends the harness is the person's, and nothing is told")
        picker.requestClose(shut)
        picker.confirmClose()
        check(!terminals.chats.contains { $0 === shut } && !shut.attention, "Closing a running chat ends it without a word")
        terminals.leaving = true
        if let pid = number(going, "pid"), pid > 1 { kill(pid, SIGTERM) }
        check(await until { departing.over } && !departing.attention, "A chat that ends while the app quits is not told about")
        terminals.leaving = false
        check(notices.count == quietly && badges.count == counted && terminals.attention == 0, "None of them notified, bounced or counted")
        for chat in [stopping, striking, interrupted, departing] { picker.requestClose(chat) }

        // A Claude Code chat that starts while Claude Code's settings send it elsewhere says so over its terminal, and runs.
        let elsewhere = try project("Elsewhere", console)
        let sent = ClaudeOverride(file: elsewhere.appendingPathComponent(".claude/settings.json").path, place: .project,
                                  keys: ["ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN"], local: false)
        overrides.set([sent])
        picker.choose(elsewhere.path)
        picker.pickModel(large)
        await picker.settled()
        picker.launch("new")
        await picker.settled()
        guard let warned = terminals.shown, warned.folder == elsewhere.path else { fatalError("FAILED: no chat opened in Elsewhere") }
        check(picker.startWarnings[warned.id] == [sent] && picker.claudeOverrides == [sent] && warned.phase != .ended(nil),
              "The chat starts, and the warning about the settings file goes with it")
        picker.dismissStartWarning(warned.id)
        check(picker.startWarnings[warned.id] == nil, "Put away, it is gone for that chat")
        overrides.set([])
        picker.requestClose(warned)
        picker.confirmClose()
        // The list is the one the checks below expect: the first project, as it was.
        picker.choose(first.path)
        await picker.settled()
        picker.show(shownChat)

        // MARK: Keeping the Mac awake

        holds = []
        picker.perform(.keepAwake)
        terminals.keepAwake(other, true)
        check(shownChat.wakeful && other.wakeful && terminals.awake && holds == [true], "Two chats that keep the Mac awake are one hold")
        picker.perform(.keepAwake)
        check(!shownChat.keepsAwake && other.wakeful && terminals.awake && holds == [true] && !picker.checked(.keepAwake),
              "Switched off for one of them, the Mac stays awake for the other")
        terminals.keepAwake(other, false)
        check(!terminals.awake && holds == [true, false], "Switched off for the last one, the Mac may sleep again")
        granted = false
        picker.perform(.keepAwake)
        check(!shownChat.keepsAwake && !shownChat.wakeful && !terminals.awake && holds == [true, false, true] && !picker.checked(.keepAwake),
              "When macOS refuses the hold, no chat claims to keep the Mac awake")
        granted = true
        terminals.keepAwake(OpenChat.still(folder: quiet.path, model: large, phase: .running), true)
        check(!terminals.awake && holds.count == 3, "A chat that is not in the window holds nothing")

        /// The holds of this very process, as macOS lists them.
        func holdsListed() -> Int {
            var all: Unmanaged<CFDictionary>?
            guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess,
                  let byProcess = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return -1 }
            return (byProcess[NSNumber(value: getpid())] ?? []).count {
                $0[kIOPMAssertionTypeKey] as? String == kIOPMAssertionTypePreventUserIdleSystemSleep
                    && $0[kIOPMAssertionNameKey] as? String == KeepAwake.reason
            }
        }
        let wakeKeeper = KeepAwake()
        check(holdsListed() == 0 && !wakeKeeper.holding, "Before anyone asks, macOS lists no hold of this process")
        check(wakeKeeper.hold(true) && wakeKeeper.hold(true) && holdsListed() == 1,
              "The hold is one that keeps the Mac from idle sleep, listed once under the app's reason however often it is asked for")
        check(!wakeKeeper.hold(false) && !wakeKeeper.hold(false) && holdsListed() == 0, "Let go, it is gone from the list")

        // MARK: Untrusted titles

        shownChat.view.send(txt: "title\n")
        check(await until { shownChat.title == "evilexe.txt next line" }, "A title with a direction override and control characters is shown as plain text")
        shownChat.view.send(txt: "long\n")
        check(await until { screen(shownChat).contains("did:long") } && shownChat.title.count <= 80 && !shownChat.title.isEmpty,
              "A title of 10,000 characters does no harm and is shown cut, if at all")

        // MARK: Commands and keys while a chat is shown

        picker.show(shownChat)
        check(picker.title(.close) == "Close Chat" && picker.enabled(.close) && picker.enabled(.newChat) && picker.enabled(.continueChat) && picker.enabled(.resume)
              && picker.enabled(.showInFinder) && picker.enabled(.find) && picker.enabled(.nextChat) && picker.enabled(.previousChat)
              && !picker.enabled(.changeModel) && !picker.enabled(.load) && !picker.enabled(.pin) && !picker.enabled(.remove),
              "While a chat is shown, chats start in its project, and the commands that change a project wait for the project")
        picker.perform(.nextChat)
        check(terminals.shown === other && terminals.takeFocusRequest(), "Show Next Chat shows the next chat and gives it the keyboard")
        picker.perform(.nextChat)
        check(terminals.shown === shownChat, "After the last chat comes the first")
        picker.perform(.previousChat)
        check(terminals.shown === other, "Show Previous Chat goes back")
        picker.select(Project(path: first.path))
        check(terminals.shown == nil && picker.title(.close) == "Close Window" && picker.enabled(.changeModel) && picker.enabled(.nextChat),
              "With a project shown, the project's commands are back and Close closes the window")
        picker.perform(.previousChat)
        check(terminals.shown === picker.chatsInOrder.last, "From a project, Show Previous Chat shows the last chat of the sidebar")
        picker.show(other)
        var closed = 0
        picker.closeWindow = { closed += 1 }
        picker.perform(.close)
        check(picker.closeRequest == other.id && closed == 0, "Command-W with a chat shown asks to close the chat, not the window")
        picker.cancelClose()
        picker.select(Project(path: first.path))
        picker.perform(.close)
        check(closed == 1 && picker.closeRequest == nil, "Command-W with a project shown closes the window")

        picker.show(other)
        _ = terminals.takeFocusRequest()
        check(KeyFocus(other.view) == .terminal && KeyFocus(NSOutlineView()) == .window && KeyFocus(NSTextView()) == .field, "The terminal is a keyboard focus of its own")
        let inner = NSTextView(frame: NSRect(x: 0, y: 0, width: 50, height: 20))
        other.view.addSubview(inner)
        check(KeyFocus(inner) == .terminal, "A field inside the terminal, such as its find bar, belongs to the terminal")
        inner.removeFromSuperview()
        func key(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        let everyKey = [key("\u{1B}", 53), key("\t", 48), key("\r", 36), key("\r", 76), key("\u{F700}", 126), key("\u{F701}", 125), key("\u{F702}", 123),
                        key("\u{F703}", 124), key("c", 8, .control), key("d", 2, .control), key("r", 15, .control), key(" ", 49), key("/", 44), key(",", 43),
                        key("w", 13, .command)]
            + "mlecrnfuo123456789".map { key(String($0), 0) }
        let chatsBefore = terminals.chats.count, pathBefore = picker.path
        check(everyKey.allSatisfy { !picker.key($0, focus: .terminal) }, "With the keyboard in the terminal the launcher takes no key: Escape, Tab, Return, arrows, Control combinations, letters or digits")
        await picker.settled()
        check(terminals.shown === other && terminals.chats.count == chatsBefore && picker.path == pathBefore && picker.screen == .projects
              && commands.isEmpty && quits == 0 && picker.closeRequest == nil && !picker.searching && picker.notice.isEmpty,
              "None of those keys started, closed, selected or searched anything")
        check("mlecrnfuo123,".allSatisfy { !picker.key(key(String($0), 0), focus: .window) } && !picker.key(key("\u{1B}", 53), focus: .window)
              && terminals.shown === other && picker.screen == .projects && terminals.chats.count == chatsBefore && quits == 0,
              "With the keyboard in the sidebar and a chat shown, the single-letter shortcuts are off, and Escape does not quit")
        // The sidebar lists each chat under its project. These two are in folders that are not in the list of projects.
        check(picker.key(key("\u{F701}", 125), focus: .window) && terminals.shown === shownChat && !terminals.takeFocusRequest(),
              "The arrow keys move through the open chats under their projects, and the keyboard stays in the sidebar")
        check(picker.key(key("\r", 36), focus: .window) && terminals.takeFocusRequest() && terminals.chats.count == chatsBefore,
              "Return on a chat in the sidebar puts the keyboard into its terminal and starts nothing")
        check(picker.key(key("\u{F701}", 125), focus: .window) && terminals.shown == nil && picker.selected != nil,
              "Past the last open chat the arrow key reaches the projects")
        check(picker.key(key("\u{F700}", 126), focus: .window) && terminals.shown === shownChat, "And back up from the project to the open chat above it")
        picker.search = "We"
        check(terminals.shown == nil && picker.selected?.path == first.path, "Searching for a project shows projects again")
        picker.search = ""

        // MARK: The line under a chat

        func lines(_ records: [[String: Any]]) -> Data {
            records.map { try! JSONSerialization.data(withJSONObject: $0) + Data("\n".utf8) }.reduce(Data(), +)
        }
        /// What Claude Code writes when a session starts: a file named after its process.
        func enlist(_ process: ProcessEntry, _ id: String, in folder: URL, began: Double = Date().timeIntervalSince1970) throws {
            try fm.createDirectory(at: registry, withIntermediateDirectories: true)
            try lines([["pid": Int(process.pid), "sessionId": id, "cwd": folder.path, "kind": "interactive", "startedAt": Int(began * 1000)]])
                .write(to: registry.appendingPathComponent("\(process.pid).json"))
        }
        func reply(_ model: String, _ more: [String: Any] = [:], usage: [String: Int] = [:], side: Bool = false) -> [String: Any] {
            (["type": "assistant", "isSidechain": side, "message": ["model": model, "usage": usage]] as [String: Any]).merging(more) { $1 }
        }
        /// Looks until the line says what it should. A look that is already on its way is waited for.
        func observed(_ done: () -> Bool) async -> Bool {
            await until(.seconds(10)) {
                if done() { return true }
                Task { await picker.observe() }
                return false
            }
        }
        func texts(_ chat: OpenChat) -> [String] { picker.status(of: chat).map(\.text) }
        picker.show(other)
        guard let shell = other.process else { fatalError("FAILED: a running chat has a shell") }
        check(await observed { looks.get() > 0 } && picker.chatFacts[other.id] == nil && texts(other) == [large, "24 of 48 GB"]
              && picker.status(of: other).map(\.kind) == [.model, .modelMemory] && picker.status(of: other)[0].help == "The model this chat was started with",
              "Until Claude Code lists a session for the chat, the line names the model the chat was started with and its memory")
        let sessionID = "0f6d3c1e-5a1b-4c7e-9d2a-3b4c5d6e7f80"
        try enlist(shell, sessionID, in: loud)
        check(await observed { picker.chatFacts[other.id] == ChatFacts() } && texts(other) == [large, "24 of 48 GB"],
              "A session that has no reply yet adds nothing to the line")
        let log = transcripts.appendingPathComponent(Sessions.folderName(loud.path)).appendingPathComponent(sessionID + ".jsonl")
        try fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        var written = lines([
            ["type": "user", "entrypoint": "cli", "message": ["role": "user", "content": "words that are nobody's business"]],
            reply(medium.lowercased(), ["effort": "xhigh"],
                  usage: ["input_tokens": 1000, "cache_creation_input_tokens": 744, "cache_read_input_tokens": 30000, "output_tokens": 1024]),
            reply("helper-model", ["effort": "low"], usage: ["input_tokens": 5], side: true),
            reply("<synthetic>"),
        ])
        try written.write(to: log)
        pace.set(["smaller": Speed(generation: 61.2, prompt: 1234)])
        check(await observed { picker.chatFacts[other.id] == ChatFacts(model: medium.lowercased(), effort: "xhigh", tokens: 32768) },
              "The newest reply of the conversation itself is read: not a helper's, and not a note Claude Code wrote on its own")
        check(!other.crowded && other.subtitle == "New chat", "A context with room left says nothing in the row")
        check(await observed { !picker.recent.isEmpty } && texts(other) == [medium, "xhigh", "32K of 256K", "61 tok/s", "1234 tok/s", "17 of 48 GB"]
              && picker.status(of: other).map(\.kind) == StatusItem.Kind.allCases.filter { !$0.load } && picker.status(of: other)[0].help == "The model that gave the newest reply"
              && picker.status(of: other)[3].help.contains("last hours"),
              "The line then says who answered, with what effort, how full the context is, how fast oMLX is right now, and the model's memory")
        func add(_ record: [String: Any]) throws {
            written += lines([record])
            try written.write(to: log)
        }
        try add(reply(medium.lowercased(), usage: ["input_tokens": 230_000]))
        check(await observed { other.crowded } && other.subtitle == "Context almost full"
              && picker.status(of: other).first { $0.kind == .context }.map { $0.pressure == .warning && $0.text == "225K of 256K" } == true,
              "A conversation that takes most of the model's context window turns the figure in the bar into a warning, and the row says so")
        try add(reply("Some-Other-Model", ["perTurnEffort": "max"], usage: ["input_tokens": 49152]))
        check(await observed { picker.chatFacts[other.id]?.model == "Some-Other-Model" } && texts(other) == ["Some-Other-Model", "max", "48K tokens"],
              "After /model the line follows. A model that oMLX does not list is named as Claude Code names it, with what is known of it")
        check(!other.crowded && other.subtitle == "New chat", "Of a model whose context window is not known nothing is said to be full")
        try add(reply(large, ["effort": "very high\u{1B}[31m"]))
        check(await observed { picker.chatFacts[other.id] == ChatFacts(model: large) } && texts(other) == [large, "24 of 48 GB"],
              "An effort that is not one plain word is not shown")
        try enlist(shell, sessionID, in: loud, began: Double(shell.started) / 1_000_000 - 3600)
        check(await observed { picker.chatFacts[other.id] == nil },
              "A listing that an earlier process with the same number left behind is not this chat's session")
        try enlist(shell, sessionID, in: loud)
        check(await observed { picker.chatFacts[other.id] == ChatFacts(model: large) }, "And the chat's own listing is")

        // The speeds of this moment, which oMLX is asked for while a running chat shows the line.
        check(inquiries.get() == 0 && picker.followEvery == .seconds(2), "Nothing asks oMLX for its speed before the window follows a chat")
        live.set([large: Pace(generation: 871.6), "another": Pace(generation: 5, prompt: 5)])
        await picker.follow()
        check(texts(other) == [large, "872 tok/s", "24 of 48 GB"] && picker.status(of: other).map(\.live) == [false, true, false]
              && picker.status(of: other)[1].help.contains("right now") && picker.followEvery == .seconds(1) && inquiries.get() == 1,
              "While the model writes, the line shows the speed oMLX measures at this moment, and oMLX is asked again a second later")
        live.set([large: Pace(prompt: 3154.4)])
        await picker.follow()
        check(texts(other) == [large, "3154 tok/s", "24 of 48 GB"] && picker.status(of: other)[1].live
              && picker.status(of: other)[1].kind == .prefill, "While it reads a prompt, the line shows how fast it reads")
        live.set([:])
        await picker.follow()
        check(texts(other) == [large, "24 of 48 GB"] && picker.followEvery == .seconds(2) && picker.pace.isEmpty,
              "Once the model rests, the line is back to what it usually shows, and oMLX is asked less often")
        live.set(nil)
        for _ in 0 ..< 5 { await picker.follow() }
        check(inquiries.get() == 8 && picker.followEvery == .seconds(10), "An oMLX that keeps saying nothing is asked rarely")
        live.set([large: Pace(generation: 40)])
        await picker.follow()
        check(texts(other).contains("40 tok/s") && picker.followEvery == .seconds(1), "And it is believed as soon as it answers again")
        let redrawn = Shared(0)
        withObservationTracking { _ = picker.pace } onChange: { redrawn.update { $0 += 1 } }
        live.set([large: Pace(generation: 40.4)])
        await picker.follow()
        check(inquiries.get() == 10 && redrawn.get() == 0 && picker.pace[large]?.generation == 40 && texts(other).contains("40 tok/s"),
              "A speed that reads the same as before is not handed on, so the line is not drawn again for it")
        live.set([large: Pace(generation: 41.2)])
        await picker.follow()
        check(redrawn.get() == 1 && texts(other).contains("41 tok/s"), "One that reads differently is")
        check(Pace.shown([large: Pace(generation: 8.26, prompt: 1234.4)]) == Pace.shown([large: Pace(generation: 8.31, prompt: 1233.6)])
              && Pace.shown([large: Pace(generation: 8.26)]) != Pace.shown([large: Pace(generation: 8.36)])
              && Pace.shown([large: Pace(generation: 5)]) != Pace.shown([large: Pace(generation: 5, prompt: 1)])
              && Pace.shown(["a": Pace(generation: 5)]) != Pace.shown(["b": Pace(generation: 5)]),
              "What counts is the text: a tenth below ten tokens a second, whole ones above, and which figure of which model")
        live.set([large: Pace(generation: 40)])
        await picker.follow()
        picker.attended = false
        await picker.follow()
        check(inquiries.get() == 12 && picker.pace.isEmpty && !texts(other).contains("40 tok/s"),
              "With the window away oMLX is not asked, and the speed of a moment ago is not kept")
        picker.attended = true
        await picker.follow()
        check(inquiries.get() == 13 && texts(other).contains("40 tok/s"), "Back on screen, the line follows again")
        picker.onScreen = false
        await picker.follow()
        check(inquiries.get() == 13 && picker.pace.isEmpty, "Nor is it asked while the window is hidden behind others or in the Dock")
        picker.onScreen = true
        await picker.follow()
        check(inquiries.get() == 14 && texts(other).contains("40 tok/s"), "And it is once the window can be seen again")

        // The listing itself, with processes that never ran.
        let listing = root.appendingPathComponent("listing"), moment = 1_800_000_000.0
        try fm.createDirectory(at: listing, withIntermediateDirectories: true)
        func register(_ pid: Int, _ record: [String: Any]) throws { try lines([record]).write(to: listing.appendingPathComponent("\(pid).json")) }
        func process(_ pid: Int32, after seconds: Double = 0) -> ProcessEntry {
            ProcessEntry(pid: pid, parent: 1, group: pid, started: Int64((moment + seconds) * 1_000_000))
        }
        let ids = (1 ... 7).map { "0000000\($0)-0000-4000-8000-000000000000" }
        try register(4001, ["pid": 4001, "sessionId": ids[0], "cwd": "/a", "startedAt": Int((moment + 1) * 1000)])
        try register(4002, ["pid": 4002, "sessionId": ids[1], "cwd": "/b", "startedAt": Int((moment + 6) * 1000)])
        try register(4003, ["pid": 4444, "sessionId": ids[2], "cwd": "/c"])
        try register(4004, ["pid": 4004, "sessionId": "../../elsewhere", "cwd": "/d"])
        try register(4005, ["pid": 4005, "sessionId": ids[4], "cwd": "relative"])
        try register(4006, ["pid": 4006, "sessionId": ids[5], "cwd": "/f", "startedAt": Int((moment - 60) * 1000)])
        try register(4007, ["pid": 4007, "sessionId": ids[6], "cwd": "/g"])
        try Data("not a listing".utf8).write(to: listing.appendingPathComponent("4008.json"))
        check(LiveSession.entry(for: [process(4002, after: 5), process(4001)], in: listing) == LiveSession.Entry(id: ids[0], folder: "/a")
              && LiveSession.entry(for: [process(4002, after: 5)], in: listing) == LiveSession.Entry(id: ids[1], folder: "/b")
              && LiveSession.entry(for: [process(4007)], in: listing)?.id == ids[6] && LiveSession.entry(for: [], in: listing) == nil,
              "A chat's session is the one its oldest process lists, and a listing that does not say when it began is believed")
        check((4003 ... 4009).filter { $0 != 4007 }.allSatisfy { LiveSession.entry(for: [process(Int32($0))], in: listing) == nil },
              "A listing for another process, with a name that is no session's, a folder that is no path, a start before its process, or no sense at all is passed over")
        check(LiveSession.transcript(LiveSession.Entry(id: sessionID, folder: loud.path), in: transcripts) == log
              && LiveSession.transcript(LiveSession.Entry(id: ids[0], folder: loud.path), in: transcripts) == nil
              && LiveSession.facts(in: log) == ChatFacts(model: large) && LiveSession.facts(in: listing.appendingPathComponent("absent.jsonl")) == nil,
              "The transcript is found in the project's folder under the session's name")

        try? await Task.sleep(for: .milliseconds(100))
        let lookedAt = looks.get()
        picker.perform(.statusBar)
        await picker.settled()
        await picker.observe()
        let askedFor = inquiries.get()
        await picker.follow()
        check(!picker.statusBar && !config.statusBar && texts(other).isEmpty && picker.title(.statusBar) == "Show Status Bar" && looks.get() == lookedAt
              && inquiries.get() == askedFor && picker.pace.isEmpty,
              "Hide Status Bar takes the line away and is saved, and nothing is read or asked for a line that does not show")
        live.set([:])
        picker.perform(.statusBar)
        await picker.settled()
        check(picker.statusBar && config.statusBar && texts(other) == [large, "24 of 48 GB"] && picker.title(.statusBar) == "Hide Status Bar",
              "Show Status Bar brings it back")
        try config.setStatusBar(false)
        picker.reload()
        let hidden = picker.statusBar
        try config.setStatusBar(true)
        picker.reload()
        check(!hidden && picker.statusBar, "A status bar that was switched off elsewhere is taken up when the settings are read again")
        check(texts(OpenChat.still(folder: loud.path, model: "mini", phase: .running)) == ["mini"]
              && texts(OpenChat.still(folder: loud.path, model: "gone", phase: .running)) == ["gone"]
              && texts(OpenChat.still(folder: loud.path, model: large, phase: .ended(0))).isEmpty,
              "A model that is not loaded shows no memory, and a chat that has ended shows no line")
        let typical = StatusItem.line(launched: large, facts: nil, catalog: result, typical: [large: Speed(generation: 42.4, prompt: 510)])
        check(typical.map(\.text) == [large, "42 tok/s", "510 tok/s", "24 of 48 GB"] && typical[1].help.contains("7 days")
              && StatusItem.line(launched: "", facts: nil, catalog: Catalog(state: .offline)).isEmpty
              && Set(StatusItem.Kind.allCases.map { StatusItem(kind: $0, text: "", help: "").symbol }).count == StatusItem.Kind.allCases.count,
              "Without a speed from the last hours the line falls back on the week's, and says which it is")
        let usual = [large: Speed(generation: 166.2, prompt: 3000)]
        func now(_ pace: [String: Pace]) -> [StatusItem] { StatusItem.line(launched: large, facts: nil, catalog: result, live: pace, recent: usual) }
        check(now([large: Pace(generation: 8.26)]).map(\.text) == [large, "8.3 tok/s", "3000 tok/s", "24 of 48 GB"]
              && now([large: Pace(generation: 8.26)]).map(\.live) == [false, true, false, false]
              && now([large: Pace(prompt: 512)]).map(\.text) == [large, "166 tok/s", "512 tok/s", "24 of 48 GB"]
              && now([large: Pace(prompt: 512)]).map(\.live) == [false, false, true, false]
              && now([large: Pace(prompt: 512)])[1].help.contains("last hours")
              && now(["other": Pace(generation: 9, prompt: 9)]).map(\.text) == [large, "166 tok/s", "3000 tok/s", "24 of 48 GB"]
              && now([:]).allSatisfy { !$0.live },
              "A speed that is not being measured this moment keeps its usual figure, so the line holds its shape, and another model's work is not this chat's")
        let brief = try open(try project("Brief", console))
        check(await until { screen(brief).contains("READY") } && terminals.shown === brief, "One more chat runs and is shown")
        guard let briefShell = brief.process else { fatalError("FAILED: a running chat has a shell") }
        try enlist(briefShell, ids[2], in: loud)
        check(await observed { picker.chatFacts[brief.id] == ChatFacts() }, "Its session is found as well")
        picker.requestClose(brief)
        picker.confirmClose()
        let cleared = await until { !terminals.busy }
        check(cleared && picker.chatFacts[brief.id] == nil && picker.chatFacts[other.id] != nil, "Closing a chat forgets what was read about it")
        try await statusLoad(root.appendingPathComponent("status-load"), result)

        // MARK: Shift+Return, dropped files, text size, colours

        let raw = try open(try project("Raw", #"""
        stty raw -echo
        printf 'RAW\r\n'
        b=$(dd bs=1 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')
        printf 'BYTE:%s\r\n' "$b"
        printf '\033[>1u'
        printf 'KITTY\r\n'
        dd bs=1 count=1 >/dev/null 2>&1
        stty sane
        """#))
        check(await until { screen(raw).contains("RAW") }, "A program can put the terminal into raw mode")
        let shiftReturn = key("\r", 36, .shift), plainReturn = key("\r", 36)
        check(!terminals.intercept(plainReturn, responder: raw.view) && !terminals.intercept(shiftReturn, responder: NSOutlineView())
              && !terminals.intercept(shiftReturn, responder: other.view) && terminals.intercept(shiftReturn, responder: raw.view),
              "Shift+Return in the shown chat's terminal is answered by the app. Return, and keys elsewhere, are not")
        check(await until { screen(raw).contains("BYTE:0a") }, "The program gets a line feed for Shift+Return")
        check(await until { screen(raw).contains("KITTY") && !raw.view.keyboardEnhancementFlags.isEmpty } && !terminals.intercept(shiftReturn, responder: raw.view),
              "Once the program has switched on the kitty keyboard protocol, Shift+Return is the terminal's to report")
        raw.view.send(txt: "x")
        check(await until { raw.phase == .ended(0) }, "The raw-mode program ends")
        picker.requestClose(raw)

        let dropped = [URL(fileURLWithPath: "/tmp/My File (1).png"), URL(fileURLWithPath: "/tmp/it's.txt")]
        check(!raw.drop(dropped) && !other.drop([]) && !other.drop([URL(string: "https://example.com")!]), "Nothing is typed into an ended chat, and a link is not a file")
        check(other.drop(dropped), "Files dropped on a running chat are taken")
        // A paste goes through SwiftTerm's own queue, so the line is ended only once it has arrived.
        check(await until { screen(other).contains("it\\'s.txt") }, "The dropped paths arrive in the terminal")
        other.view.send(txt: "\n")
        check(await until { screen(other).contains(#"did:/tmp/My\ File\ \(1\).png /tmp/it\'s.txt"#) }, "They are typed as quoted paths with a space after each")
        // One that is kept to its folder can't read the person's file: it gets a copy, and the window says so.
        let desktop = root.appendingPathComponent("desktop"), aside = root.appendingPathComponent("aside").path, mode = other.chatMode
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        try Data("beans".utf8).write(to: desktop.appendingPathComponent("beans.txt"))
        other.chatMode.keptTo = { KeptFiles(readable: [$0.folder], into: aside, tells: false, aside: true) }
        check(other.drop([desktop.appendingPathComponent("beans.txt")]) && !FileManager.default.fileExists(atPath: other.folder + "/beans.txt"), "A file from elsewhere is taken in a chat that is kept to its folder")
        check(await until { picker.notice == "beans.txt goes as a copy: the chat can't change your file." } && FileManager.default.fileExists(atPath: aside + "/beans.txt"),
              "It goes as a copy that the chat can read: \(picker.notice)")
        check(await until { screen(other).contains("beans.txt") }, "whose path is typed")
        other.chatMode = mode
        picker.notice = ""

        picker.show(other)
        picker.perform(.biggerText)
        picker.perform(.biggerText)
        await picker.settled()
        check(terminals.fontSize == 15 && other.view.font.pointSize == 15 && shownChat.view.font.pointSize == 15 && config.fontSize == 15,
              "Bigger changes the text of every open chat and is saved")
        picker.reload()
        check(terminals.fontSize == 15, "Reading the settings again keeps the size")
        for _ in 0 ..< 20 { picker.perform(.biggerText) }
        await picker.settled()
        check(terminals.fontSize == 24 && !picker.enabled(.biggerText) && picker.enabled(.smallerText) && config.fontSize == 24, "Text stops growing at 24 points")
        for _ in 0 ..< 20 { picker.perform(.smallerText) }
        await picker.settled()
        check(terminals.fontSize == 10 && !picker.enabled(.smallerText) && config.fontSize == 10, "And stops shrinking at 10")
        picker.perform(.defaultText)
        await picker.settled()
        check(terminals.fontSize == 13 && other.view.font.pointSize == 13 && config.fontSize == 13, "Default Text Size is 13 points")
        let fresh = try open(plain)
        check(await until { fresh.phase == .ended(0) } && fresh.view.font.pointSize == 13, "A new chat starts at the size that is set")
        picker.requestClose(fresh)

        let system = TerminalFont.font(13).fontName
        check(terminals.fontFamily == TerminalFont.system && other.view.font.fontName == system, "Until a font is chosen the terminal has the system's")
        picker.setFontFamily("Menlo")
        await picker.settled()
        check(terminals.fontFamily == "Menlo" && other.view.font.fontName == "Menlo-Regular" && shownChat.view.font.fontName == "Menlo-Regular"
              && other.view.font.pointSize == 13 && config.fontFamily == "Menlo" && picker.settingsNotice.isEmpty,
              "A font chosen in Settings changes the text of every open chat and is saved")
        picker.perform(.biggerText)
        await picker.settled()
        check(other.view.font.fontName == "Menlo-Regular" && other.view.font.pointSize == 14, "Bigger keeps the font")
        picker.perform(.defaultText)
        await picker.settled()
        let inMenlo = try open(plain)
        check(await until { inMenlo.phase == .ended(0) } && inMenlo.view.font.fontName == "Menlo-Regular" && inMenlo.view.font.pointSize == 13,
              "A new chat starts in the font that is set")
        picker.requestClose(inMenlo)
        picker.reload()
        check(terminals.fontFamily == "Menlo" && other.view.font.fontName == "Menlo-Regular", "Reading the settings again keeps the font")
        // What another window of the app, or a hand, wrote into the settings.
        try config.setFontFamily("Courier New")
        picker.reload()
        check(terminals.fontFamily == "Courier New" && other.view.font.familyName == "Courier New",
              "A font that was set elsewhere is taken up when the settings are read again")
        try config.setFontFamily("No Such Font 4711")
        picker.reload()
        check(terminals.fontFamily == "No Such Font 4711" && other.view.font.fontName == system,
              "A font that is not installed leaves the system's font in the terminal, and the choice stands for when it is back")
        picker.setFontFamily(TerminalFont.system)
        await picker.settled()
        check(terminals.fontFamily.isEmpty && config.fontFamily.isEmpty && other.view.font.fontName == system
              && (try? String(contentsOf: config.file("font-family"), encoding: .utf8)) == "\n", "System Monospaced is the font macOS brings")
        picker.listFonts()
        check(await until { picker.fontFamilies.contains("Menlo") } && !picker.fontFamilies.contains("Helvetica"),
              "The Settings window lists the fonts when it opens")

        let colours = try project("Colours", #"""
        ask() { stty raw -echo; printf '\033]11;?\007'; r=$(dd bs=1 count=23 2>/dev/null | od -An -c | tr -d ' \n'); stty sane; echo "BG$1:$r"; }
        ask 1
        IFS= read -r rest
        ask 2
        IFS= read -r rest
        """#)
        check(terminals.theme == .light, "Chats start light until the app says otherwise")
        let painted = try open(colours)
        check(await until { screen(painted).contains("BG1:033]11;rgb:ffff/ffff/ffff") }, "A program that asks for the background colour is told the light one")
        terminals.setTheme(.dark)
        check(painted.view.nativeBackgroundColor == TerminalTheme.color(0x1E1E1E) && other.view.nativeBackgroundColor == TerminalTheme.color(0x1E1E1E)
              && painted.view.nativeForegroundColor == TerminalTheme.color(TerminalTheme.dark.text),
              "When the appearance changes, every open chat changes with it")
        painted.view.send(txt: "\n")
        check(await until { screen(painted).contains("BG2:033]11;rgb:1e1e/1e1e/1e1e") }, "And the same program is then told the dark colour")
        let night = try open(plain)
        check(night.view.nativeBackgroundColor == TerminalTheme.color(0x1E1E1E), "A chat opened in dark mode starts dark")
        terminals.setTheme(.light)
        picker.requestClose(night)
        painted.view.send(txt: "\n")
        check(await until { painted.over }, "The program that asked for the colours ends")
        picker.requestClose(painted)

        // MARK: What can go wrong

        var lost = setup
        lost.shell = ChatShell(path: root.appendingPathComponent("no-such-shell").path, flags: [])
        let shellless = terminals.open(try ChatLaunch.make(mode: .new, path: plain.path, model: large, setup: lost), mode: .new, model: large)
        shellless.begin()
        check(await until { shellless.over } && shellless.phase == .ended(127) && shellless.outcome == "The chat could not be started (code 127)",
              "A shell that cannot be run ends the chat at once, with a word about it")
        picker.requestClose(shellless)
        let quick = try open(try project("Quick", #"echo "oMLX is not running."; exit 3"#))
        check(await until { quick.phase == .ended(3) } && screen(quick).contains("oMLX is not running.") && quick.outcome == "Claude Code stopped (exit code 3)",
              "A program that gives up within a second leaves its reason in the terminal")
        picker.requestClose(quick)

        let big = try open(try project("Big", #"""
        yes "$(printf 'x%.0s' $(seq 1 119))" | head -c 200000000
        echo
        echo BIG-DONE
        """#))
        let memoryBefore = resident(), bigStart = clock.now
        // Its text is looked at once it is over: taking 10,000 lines out again and again would hold up what is still to come.
        check(await until(.seconds(120)) { big.over && screen(big).contains("BIG-DONE") }, "200 MB of output goes through the terminal")
        check(await until { big.over }, "And the program that printed it ends")
        let grown = resident() - memoryBefore
        print("      (200 MB of output took \(clock.now - bigStart), memory grew by \(grown / 1_048_576) MB)")
        check(grown < 400 * 1_048_576 && screen(big).split(separator: "\n").count <= 10_200,
              "After 200 MB of output the terminal holds 10,000 lines of scrollback and no more")
        picker.requestClose(big)

        var scriptless = setup
        scriptless.script = { nil }
        let orphan = PickerState(store: config, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in result },
                                 services: inert, setup: scriptless)
        orphan.catalog = result
        orphan.choose(first.path)
        orphan.launch("new")
        await orphan.settled()
        check(orphan.terminals.chats.isEmpty && orphan.notice == LauncherError.script.rawValue && commands.isEmpty,
              "Without the launcher script nothing opens, and the window says to rebuild the app")
        let vanishing = try project("Vanishing", "exit 0")
        picker.choose(vanishing.path)
        picker.pickModel(large)
        await picker.settled()
        try fm.removeItem(at: vanishing)
        let countBefore = terminals.chats.count
        picker.launch("new")
        await picker.settled()
        check(terminals.chats.count == countBefore && picker.notice == LauncherError.missing.rawValue, "A folder that disappears before the start opens no chat")

        // The shells the app really starts, as it starts them: a login shell that is interactive and hands over
        // to the script. Their own files come from the throwaway home, so nothing of the owner's is read.
        try "".write(to: throwaway.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        for path in ["/bin/zsh", "/bin/bash"] {
            var real = setup
            real.shell = ChatShell.named(path)
            let odd = try project("-e \"$(id)\" 'x' `id` \\ š 名 " + real.shell.name, "echo SHELL-DONE; exit 4")
            let model = "odd $HOME `id` 'm' \"q\" -x"
            let chat = terminals.open(try ChatLaunch.make(mode: .new, path: odd.path, model: model, setup: real), mode: .new, model: model)
            chat.begin()
            check(await until { chat.over } && chat.phase == .ended(4) && screen(chat).contains("SHELL-DONE") && real.shell.flags == ["-l", "-i"],
                  "\(real.shell.name) -l -i runs the script and passes its exit status on")
            let passed = (try? Data(contentsOf: odd.appendingPathComponent("args"))).map { String(decoding: $0, as: UTF8.self) }
            let handed = ((try? String(contentsOf: odd.appendingPathComponent("env"), encoding: .utf8)) ?? "").split(separator: "\n")
            check(passed == ["--native", "new", odd.path, model, "claude"].map { $0 + "\0" }.joined() && handed.contains("HOME=\(throwaway.path)")
                  && handed.contains("SHELLSTAR_EMBEDDED=1") && handed.contains("TERM=xterm-256color"),
                  "\(real.shell.name) hands a folder that starts with a dash, quotes, a dollar, backticks and a backslash over byte for byte")
            picker.requestClose(chat)
        }

        // A chat that is closed before its program was started, while another one starts.
        let unborn = try project("Unborn", "echo BORN; sleep 300")
        let early = terminals.open(try ChatLaunch.make(mode: .new, path: unborn.path, model: large, setup: setup), mode: .new, model: large)
        let beside = terminals.open(try ChatLaunch.make(mode: .new, path: quiet.path, model: large, setup: setup), mode: .new, model: large)
        check(early.phase == .starting && beside.phase == .starting && terminals.quitQuestion?.contains("running chats") == true,
              "A chat that is about to start counts as running when the app asks before quitting")
        picker.requestClose(early)
        check(picker.closeRequest == early.id, "Closing a chat that is still starting asks, as for a running one")
        picker.confirmClose()
        // The start that was put off for a moment, in case the window never places the terminal, comes due now.
        try await Task.sleep(for: .milliseconds(700))
        check(early.over && !fm.fileExists(atPath: unborn.appendingPathComponent("pid").path) && beside.running
              && !terminals.chats.contains { $0 === early }, "Closed before its start, a chat never runs its program, and the chat beside it starts")
        check(await until { screen(beside).contains("READY") }, "The other chat is not disturbed")
        picker.requestClose(beside)
        picker.confirmClose()

        // The folder of an ended chat goes away, and then Resume and New Chat are pressed under it.
        let fleeting = try open(try project("Fleeting", "exit 0"))
        check(await until { fleeting.phase == .ended(0) }, "A chat ends")
        try fm.removeItem(atPath: fleeting.folder)
        picker.resume(in: fleeting)
        await picker.settled()
        check(fleeting.phase == .ended(0) && picker.notice == LauncherError.missing.rawValue && terminals.chats.contains { $0 === fleeting },
              "Resume under a chat whose folder is gone says so and leaves the chat and its text")
        picker.restart(fleeting)
        await picker.settled()
        check(fleeting.over && picker.notice == LauncherError.missing.rawValue, "So does New Chat")
        picker.requestClose(fleeting)
        picker.notice = ""

        // The same project twice, and a project that leaves the list while its chat runs.
        picker.choose(quiet.path)
        picker.pickModel(medium)
        await picker.settled()
        picker.launch("new")
        await picker.settled()
        guard let twin = terminals.shown, twin !== shownChat else { fatalError("FAILED: no second chat for the project") }
        twin.begin()
        check(await until { screen(twin).contains("READY") } && twin.folder == shownChat.folder && twin.model == medium && shownChat.running
              && twin.view !== shownChat.view, "The same project can have two chats open, each with its own terminal")
        picker.edit(Project(path: quiet.path), remove: true)
        await picker.settled()
        check(!picker.projects.contains { $0.path == quiet.path } && twin.running && shownChat.running && terminals.chats.contains { $0 === twin },
              "Removing a project from the list leaves its open chats running")
        picker.show(twin)
        check(terminals.shown === twin && picker.enabled(.newChat), "The chat of a removed project can still be shown, and New Chat still applies")
        let beforeNew = terminals.chats.count
        picker.perform(.newChat)
        await picker.settled()
        check(terminals.chats.count == beforeNew && terminals.shown == nil && picker.projects.contains { $0.path == quiet.path }
              && picker.selected?.path == quiet.path && picker.drafts.focus == quiet.path, "Command-N in a shown chat goes to that chat's project, and lists it again")
        picker.launch("new")
        await picker.settled()
        check(terminals.chats.count == beforeNew + 1 && terminals.shown?.folder == quiet.path, "where another chat begins")
        terminals.shown?.begin()

        // A folder dropped on the window, or handed over by another copy of the app, while a chat is shown.
        picker.show(twin)
        check(picker.open([first]) && terminals.shown == nil && picker.selected?.path == first.path && twin.running,
              "A folder dropped on the window while a chat is shown selects the project and leaves the chat running")
        picker.show(twin)
        let opened = terminals.chats.count
        picker.open([first], launch: true)
        await picker.settled()
        check(terminals.chats.count == opened && terminals.shown == nil && picker.path == first.path && picker.drafts.focus == first.path && twin.running && commands.isEmpty,
              "A folder opened with the app while chats run shows its page, to write in, and leaves them running")
        picker.launch("new")
        await picker.settled()
        check(terminals.chats.count == opened + 1 && terminals.shown?.folder == first.path && commands.isEmpty, "where one more chat begins in the window")
        terminals.shown?.begin()

        // MARK: The launcher script itself, with a pretend chat
        //
        // Up to here a stand-in played the script. This is the real Shellstar.command, as the app starts it. It is
        // copied into a bundle of its own, whose helper knows one model and asks no server. Its omlx-cli is the demo
        // program, which opens a pretend chat. `open` and `osascript` are stand-ins that only write down that they ran.
        let demo = fm.currentDirectoryPath + "/build/Demo"
        guard fm.isExecutableFile(atPath: demo) else { fatalError("FAILED: build/Demo is there. Tests/run.sh builds it") }
        let bundle = root.appendingPathComponent("Real.app/Contents"), tools = root.appendingPathComponent("bin")
        let settings = root.appendingPathComponent("real-config")
        for folder in [bundle.appendingPathComponent("Resources"), bundle.appendingPathComponent("MacOS"), tools, settings] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let genuineScript = bundle.appendingPathComponent("Resources/Shellstar.command")
        try fm.copyItem(atPath: "Shellstar.command", toPath: genuineScript.path)
        func tool(_ url: URL, _ text: String) throws {
            try ("#!/bin/sh\n" + text + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try tool(bundle.appendingPathComponent("MacOS/Launcher"),
                 #"if [ "$1" = --snapshot ]; then printf 'status\tready\tOnline\nmodel\tQwen4\t1M · Loaded\t1\n'; fi"#)
        for name in ["open", "osascript"] { try tool(tools.appendingPathComponent(name), #"echo "$0 $*" >> "$HOME/windows""#) }
        // How long the script means to wait is read from what it asks of `sleep`: on a busy Mac each turn takes longer.
        try tool(tools.appendingPathComponent("sleep"), #"echo "$1" >> "$HOME/waits"; exec /bin/sleep "$1""#)
        try "MODEL=\"\"\nWINDOW_SIZE=\"\"\nANIMATE=0\nMOUSE=0\nMIN_SESSION=2\n".write(to: settings.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        var genuine = ChatSetup()
        genuine.script = { genuineScript.path }
        genuine.shell = ChatShell(path: "/bin/sh", flags: [])
        genuine.release = "0.4.0"
        genuine.environment = ["HOME": throwaway.path, "PATH": tools.path + ":/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "en_US.UTF-8",
                               "SHELLSTAR_CONFIG_DIR": settings.path, "SHELLSTAR_OMLX_CLI": demo, "CLAUDE_CONFIG_DIR": root.appendingPathComponent("claude").path]
        let tea = try project("Pretend Čaj", "")
        func pretend(_ mode: ChatMode, model: String = "Qwen4", in chat: OpenChat? = nil) throws -> OpenChat {
            let launch = try ChatLaunch.make(mode: mode, path: tea.path, model: model, setup: genuine)
            let chat = chat.map { terminals.restart($0, launch, mode: mode, model: model); return $0 } ?? terminals.open(launch, mode: mode, model: model)
            chat.begin()
            return chat
        }
        let acted = try pretend(.new)
        check(await until { screen(acted).contains("╰") && screen(acted).contains("Pretend chat") && acted.title == "✳ Pretend chat"
                            && !acted.view.keyboardEnhancementFlags.isEmpty }
              && screen(acted).contains("Pretend Čaj") && screen(acted).contains("new chat") && screen(acted).contains("Qwen4") && acted.running,
              "The script prints its card for the folder and the model, and starts the tool, which names the chat and asks for the keyboard protocol")
        let cast = ProcessTree.members(of: acted.view.process.shellPid, in: ProcessTree.table())
        check(cast.count >= 2 && cast.contains { $0.pid == acted.view.process.shellPid }, "The script and the tool are both the chat's processes")
        let places = cast.compactMap { place(of: $0.pid) }
        check(place(of: acted.view.process.shellPid) == "/"
              && places.contains((try? tea.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? "-"),
              "The real script stays out of the project, where no file of it can pass for a program of the script's own, and the tool is in it")
        terminals.show(nil)
        acted.view.send(txt: "hello\r")
        check(await until { acted.attention && acted.title == "✳ Pretend: hello" } && screen(acted).contains("Pretend answer 1."),
              "A message is answered, and the answer's bell and notification mark the chat while another thing is shown")
        acted.view.send(txt: "/exit\r")
        check(await until { acted.over } && acted.phase == .ended(0) && acted.outcome == "Chat ended" && acted.view.keyboardEnhancementFlags.isEmpty
              && screen(acted).contains("Pretend answer 1.") && !screen(acted).contains("session ended") && cast.allSatisfy { !ProcessTree.alive($0) },
              "/exit ends the script with the tool's status 0: the chat has ended, its text stays, and no menu of the script follows")
        _ = try pretend(.continue, in: acted)
        check(await until { screen(acted).contains("╰") && screen(acted).contains("Continuing the last pretend chat.") } && screen(acted).contains("continuing the last chat"),
              "Resume under it starts the script again with continue, and the tool gets --continue")
        acted.view.send(txt: "/fail\r")
        check(await until { acted.over } && acted.phase == .ended(3) && acted.outcome == "Claude Code stopped (exit code 3)",
              "A tool that quits with status 3 gives the chat that status")
        _ = try pretend(.new, model: "Qwen9", in: acted)
        check(await until { acted.over } && acted.phase == .ended(78) && acted.title == "Could not start" && acted.subtitle == "Could not start"
              && screen(acted).contains("Qwen9 is unavailable") && acted.outcome == "The chat could not be started",
              "A model that is gone starts nothing: the script says why, calls the chat Could not start and ends with status 78, without waiting for a key")
        _ = try pretend(.new, in: acted)
        check(await until { screen(acted).contains("╰") }, "The chat starts once more")
        acted.view.send(txt: "/hang\r")
        check(await until { screen(acted).contains("A pretend hang") }, "Its tool stops answering and ignores SIGHUP and SIGTERM")
        // First the hang-up alone, which a closing terminal sends: the app, which kills what is left after 2 seconds, has no part in this.
        let deaf = ProcessTree.members(of: acted.view.process.shellPid, in: ProcessTree.table()), waits = throwaway.appendingPathComponent("waits")
        let openings = throwaway.appendingPathComponent("windows"), hangup = ContinuousClock().now
        try? fm.removeItem(at: waits)
        kill(acted.view.process.shellPid, SIGHUP)
        check(await until(.seconds(20)) { acted.over } && acted.phase == .ended(129) && deaf.count >= 2 && !deaf.contains(where: ProcessTree.alive),
              "A hang-up ends the script, and the script ends the tool that hangs")
        let secondsGiven = ((try? String(contentsOf: waits, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { Double($0) }.reduce(0, +)
        check(secondsGiven > 1.4 && secondsGiven < 2 && ContinuousClock().now - hangup > .seconds(1.4) && !fm.fileExists(atPath: openings.path),
              "The script gives the tool its second and a half, for both of the app's signals, and then kills it, sooner than the app would have. Nothing was opened")
        _ = try pretend(.new, in: acted)
        check(await until { screen(acted).contains("╰") }, "The chat starts after that as well")
        acted.view.send(txt: "/hang\r")
        check(await until { screen(acted).contains("A pretend hang") }, "Its tool hangs again")
        let hung = ProcessTree.members(of: acted.view.process.shellPid, in: ProcessTree.table()), holding = masters()
        terminals.close(acted)
        check(await until(.seconds(6)) { !hung.contains(where: ProcessTree.alive) } && hung.count >= 2 && holding > ptys && !fm.fileExists(atPath: openings.path),
              "Closing the chat ends the script and the tool that hangs")

        // MARK: Terminal as the place for chats

        picker.setChatPlace(.terminal)
        await picker.settled()
        check(config.chatPlace == .terminal && picker.chatPlace == .terminal, "Open Chats In is saved")
        let inWindow = terminals.chats.count
        picker.select(Project(path: first.path))
        picker.launch("new")
        await picker.settled()
        check(commands == [["--native", "new", first.path, large, "claude"]] && terminals.chats.count == inWindow && quits == 0,
              "With Terminal as the setting a chat goes to Terminal, and the app stays while chats are open in the window")
        picker.openTerminal()
        await picker.settled()
        check(commands.last == [] && quits == 0, "Open Terminal Menu does not quit the app either while chats are open")
        await terminals.closeAll()
        check(terminals.chats.isEmpty && !terminals.busy, "Every chat of these checks is closed")
        picker.launch("continue")
        await picker.settled()
        check(commands.last == ["--native", "continue", first.path, large, "claude"] && quits == 1 && terminals.chats.isEmpty,
              "With no chat open, handing a chat to Terminal quits the app as before")
        picker.openTerminal()
        await picker.settled()
        check(quits == 2, "And so does Open Terminal Menu")
        picker.setChatPlace(.window)
        await picker.settled()
        check(config.chatPlace == .window, "This Window can be chosen again")

        // MARK: Quitting and closing the window with chats open

        guard let app = NSApp as? TestApp else { fatalError("FAILED: The checks must not use the real application object") }
        // Without the item in the menu bar the app is its window: closing it ends the chats, and asks first.
        let deskStore = Store(root.appendingPathComponent("desk"))
        try deskStore.setMenuBar(false)
        let desk = PickerState(store: deskStore, handoff: { commands.append($0) }, chats: { _ in sample },
                               fetch: { _, _ in result }, services: inert, setup: setup)
        let delegate = AppDelegate(forceWindow: true, state: desk)
        var windows: [NSWindow] = [], questions: [String] = [], answer = false
        delegate.front = { window, _ in windows.append(window) }
        delegate.confirm = { questions.append($0); return answer }
        typedSwitches(true)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        check(typedChanges.isEmpty, "The app turns off what macOS changes in typed text, for all its fields: \(typedChanges)")
        // The window of the checks is never on a screen, so it has no room to make.
        desk.terminals.makeRoom = {}
        desk.terminals.effects = terminals.effects
        guard let main = windows.first else { fatalError("FAILED: The app delegate makes a window") }
        // ⌘K in another window of the app's, as Settings: that one has the keyboard again after Esc, and after ⌘K once more.
        do {
            let before = windows, other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
            other.isReleasedWhenClosed = false
            var back: [NSWindow] = []
            (delegate.goTo.put, delegate.goTo.take, delegate.goTo.again) = ({ _, _ in }, { _, _ in }, { back.append($0) })
            delegate.keyWindow = { other }
            desk.openGoTo("")
            check(delegate.goTo.shown && windows.last === main && back.isEmpty, "⌘K in Settings brings the app's window forward, with Go To… over it")
            desk.openGoTo("")
            check(!delegate.goTo.shown && back.count == 1 && back.first === other, "and gone again without going anywhere, Settings is in front as before")
            delegate.keyWindow = { main }
            desk.openGoTo("")
            desk.openGoTo("")
            check(!delegate.goTo.shown && back.count == 1, "From the app's own window nothing else comes forward")
            delegate.keyWindow = { NSApp.keyWindow }
            windows = before
        }
        func start(_ folder: URL) throws -> OpenChat {
            let chat = desk.terminals.open(try ChatLaunch.make(mode: .new, path: folder.path, model: large, setup: setup), mode: .new, model: large)
            chat.begin()
            return chat
        }
        check(delegate.applicationShouldTerminate(app) == .terminateNow && delegate.windowShouldClose(main) && questions.isEmpty,
              "With no chat open, quitting and closing the window ask nothing")
        let kept = try start(quiet)
        check(await until { screen(kept).contains("READY") }, "A chat runs in the app delegate's window")
        let asks = app.replies.count, ends = app.quits
        check(delegate.applicationShouldTerminate(app) == .terminateCancel && questions == ["Quit and end 1 running chat?"] && kept.running
              && desk.terminals.chats.count == 1, "Quit with a chat running asks first, and Cancel keeps the chat and the app")
        check(!delegate.windowShouldClose(main) && questions.count == 2 && kept.running, "Closing the window asks the same, and Cancel keeps the window")
        // Another copy of the app that was asked to open a folder hands it over. Any process can post that.
        desk.show(kept)
        let fronts = windows.count
        DistributedNotificationCenter.default().postNotificationName(AppDelegate.show, object: WindowClaim.key(desk.store),
                                                                     userInfo: ["folders": [stubborn.path]], deliverImmediately: true)
        check(await until { desk.path == stubborn.path && windows.count > fronts } && desk.terminals.shown === kept && kept.running,
              "A folder that is handed over is listed and selected, and the running chat that is shown keeps the window and the keyboard")
        check(desk.open([detached]) && desk.terminals.shown == nil && desk.path == detached.path,
              "A folder that is dropped on the window is shown at once")
        desk.show(kept)
        let spare = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        let fixed = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        let question = Attached(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        question.owner = main
        for made in [spare, fixed, question] { made.isReleasedWhenClosed = false }
        check(AppDelegate.aside(key: spare, main: main) === spare && AppDelegate.aside(key: main, main: main) == nil
              && AppDelegate.aside(key: nil, main: main) == nil && AppDelegate.aside(key: fixed, main: main) == nil
              && AppDelegate.aside(key: question, main: main) == nil,
              "Command-W closes Settings or About when that window has the keyboard. The launcher's window and a question on it are the launcher's own")
        check(delegate.windowShouldClose(NSWindow()) && questions.count == 2, "Another window, such as Settings, closes without a question")
        answer = true
        let keptPid = number(quiet, "pid")
        check(delegate.applicationShouldTerminate(app) == .terminateLater && questions.count == 3, "After a yes the quit waits for the chats to end")
        check(await until { app.replies.count == asks + 1 } && app.replies.last == true && desk.terminals.chats.isEmpty && gone(keptPid) && app.quits == ends,
              "Then every chat's program has ended, and the app is told to go on quitting")
        // A launch that is on its way when the app is told to quit: its chat opens while the app waits.
        desk.catalog = result
        desk.choose(quiet.path)
        desk.pickModel(large)
        await desk.settled()
        desk.launch("new")
        let answered = app.replies.count
        check(desk.busy && desk.terminals.chats.isEmpty && delegate.applicationShouldTerminate(app) == .terminateLater && questions.count == 3,
              "A chat is being launched when the app is told to quit. Nothing runs yet, so nothing is asked")
        check(await until { app.replies.count == answered + 1 } && app.replies.last == true && desk.terminals.chats.isEmpty && !desk.terminals.busy && !desk.busy,
              "The chat of that launch is ended before the app goes: no chat outlives the quit that it raced")
        let last = try start(stubborn)
        check(await until { screen(last).contains("STUBBORN") } && desk.terminals.quitQuestion == "Quit and end 1 running chat?", "One more chat, which ignores what it is told")
        let lastPids = [number(stubborn, "pid"), number(stubborn, "grandchild")]
        check(delegate.windowShouldClose(main) && questions.count == 4 && last.running, "A yes lets the window close")
        delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: main))
        // AppKit quits an app whose last window has closed. That quit comes before the chats' programs are gone.
        let replies = app.replies.count
        check(desk.terminals.chats.isEmpty && desk.terminals.busy && delegate.applicationShouldTerminate(app) == .terminateLater && questions.count == 4,
              "The quit that AppKit sends after the window has closed asks nothing more, and waits for the programs to end")
        check(await until { app.quits == ends + 1 && app.replies.count == replies + 1 } && lastPids.allSatisfy(gone) && !desk.terminals.busy && questions.count == 4,
              "Closing the window ends the chats first, by force where it must, and then the app, with no second question")
        check(delegate.applicationShouldTerminate(app) == .terminateNow && questions.count == 4, "The quit that follows asks nothing and waits for nothing")

        // MARK: The item in the menu bar, and a window that closes while chats run

        try await menuBarMark(temp)
        check(ChatTally().summary == "No chat is running" && ChatTally(running: 1).summary == "1 chat running"
              && ChatTally(running: 3, working: 1, waiting: 2).summary == "3 chats running, 1 working, 2 waiting for you"
              && ChatTally(running: 0, waiting: 1).summary == "0 chats running, 1 waiting for you",
              "What the item says about the chats, for the tooltip and VoiceOver")
        check(MenuBarMark.label(0) == "" && MenuBarMark.label(3) == "3" && MenuBarMark.label(12) == "9+"
              && MenuBarMark.size(ChatTally()) == CGSize(width: 16, height: 16)
              && MenuBarMark.size(ChatTally(running: 1, working: 1)) == CGSize(width: 16, height: 16)
              && MenuBarMark.size(ChatTally(running: 1, waiting: 1)) == CGSize(width: 33, height: 16)
              && MenuBarMark.size(ChatTally(running: 2, working: 1, waiting: 1)) == CGSize(width: 33, height: 16)
              && MenuBarMark.size(ChatTally(waiting: 12)).width > MenuBarMark.size(ChatTally(waiting: 1)).width,
              "The item is the mark alone, as wide whether or not a chat works, and grows by a badge for the chats that wait")
        /// The item as a Retina display draws it, two pixels to a point. Row 0 is the top.
        func barPixels(_ tally: ChatTally, frame: Int = 0, still: Bool = false) -> (Int, Int) -> Int {
            let image = MenuBarMark.image(tally, frame: frame, still: still)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 2), pixelsHigh: Int(image.size.height * 2),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = image.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(origin: .zero, size: image.size))
            NSGraphicsContext.restoreGraphicsState()
            return { x, y in Int(((rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) * 255).rounded()) }
        }
        let barPlain = barPixels(ChatTally())
        check(MenuBarMark.image(ChatTally()).isTemplate && abs(MenuBarMark.star.x - 12.01) < 0.01 && MenuBarMark.star.y == 8
              && barPlain(0, 0) == 0 && barPlain(0, 2) == 0 && barPlain(12, 16) == 255 && barPlain(15, 16) == 0 && barPlain(18, 16) == 0
              && barPlain(24, 16) == 255 && barPlain(24, 9) == 255 && barPlain(24, 7) == 0 && barPlain(28, 13) == 255
              && barPlain(26, 11) == 0 && barPlain(30, 16) == 0,
              "The mark is one colour for macOS to tint: a prompt's chevron, a gap, and an upright asterisk of six arms beside its point")
        let barTurned = barPixels(ChatTally(running: 1, working: 1), frame: 5)
        // A sixth of a turn brings every arm to where the next one was: the turn has no seam.
        let starUpright = ShellstarMark.asterisk(height: 11.5, center: .zero), starTurned = ShellstarMark.asterisk(height: 11.5, center: .zero, turn: .pi / 3)
        let starSeamless = starUpright.count == 18 && starUpright.indices.allSatisfy { index in
            let other = starUpright[(index + starUpright.count - 3) % starUpright.count]
            return abs(starTurned[index].x - other.x) < 1e-9 && abs(starTurned[index].y - other.y) < 1e-9
        }
        let barWork = barPixels(ChatTally(running: 1, working: 1))
        let barCalm = barPixels(ChatTally(running: 1, working: 1), frame: 5, still: true)
        check(barWork(24, 9) == 255 && barWork(30, 16) == 0 && barTurned(24, 9) == 0 && barTurned(28, 13) == 0 && barTurned(30, 16) == 255
              && barTurned(18, 16) == 255 && barTurned(15, 16) == 0 && barTurned(12, 16) == 255 && barTurned(24, 16) == 255
              && (1 ... 254).contains(barPixels(ChatTally(running: 1, working: 1), frame: 2)(26, 11)) && starSeamless
              && barPixels(ChatTally(running: 1), frame: 5)(30, 16) == 0 && barPixels(ChatTally(running: 1), frame: 5)(24, 9) == 255
              && barCalm(24, 16) == 0 && barCalm(24, 9) == 255 && barCalm(28, 13) == 255 && barCalm(30, 16) == 0 && barCalm(12, 16) == 255
              && MenuBarMark.frames == 10 && MenuBarMark.pace == 0.1,
              "While a chat works the asterisk turns, a sixth of a turn a second, clear of the chevron, and after ten steps it looks as it did. For whoever wants less motion it stays upright, with a hole in its middle")
        let barBadge = barPixels(ChatTally(running: 1, waiting: 1))
        let barNumber = (45 ..< 61).flatMap { x in (8 ..< 24).map { barBadge(x, $0) } }
        check(barBadge(41, 16) == 255 && barBadge(64, 16) == 255 && barBadge(38, 16) == 0 && barBadge(67, 16) == 0
              && barNumber.contains(0) && barNumber.contains(255) && barBadge(53, 1) == 0 && barBadge(24, 16) == 255 && barBadge(36, 16) == 0,
              "The badge is a filled pill, and the number in it is a hole")
        let iconPicture = try? String(contentsOfFile: "AppIcon.icon/Assets/Shellstar Mark.svg", encoding: .utf8)
        let iconJSON = (try? Data(contentsOf: URL(fileURLWithPath: "AppIcon.icon/icon.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let iconLayer = ((iconJSON?["groups"] as? [[String: Any]])?.first?["layers"] as? [[String: Any]])?.first
        check(iconPicture == ShellstarMark.svg() && iconLayer?["image-name"] as? String == "Shellstar Mark.svg",
              "The icon's picture is the mark the menu bar draws, from the same numbers")

        let barStore = Store(root.appendingPathComponent("tray"))
        let barState = PickerState(store: barStore, handoff: { commands.append($0) }, chats: { _ in sample },
                                   fetch: { _, _ in result }, services: inert, setup: setup)
        let barDelegate = AppDelegate(forceWindow: true, state: barState)
        var barWindows: [NSWindow] = [], barForward: [Bool] = [], barQuestions: [String] = []
        barDelegate.front = { barWindows.append($0); barForward.append($1) }
        barDelegate.confirm = { barQuestions.append($0); return false }
        barDelegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        barState.terminals.makeRoom = {}
        barState.terminals.effects = terminals.effects
        guard let barWindow = barWindows.first, let barItem = barDelegate.menuBar else {
            fatalError("FAILED: The app delegate makes a window and its menu bar item")
        }
        // A chat's row leads its name with the chat's mark, and a menu item's title is all of that.
        func barName(_ entry: NSMenuItem) -> String { entry.title.replacingOccurrences(of: "\u{FFFC}\t", with: "") }
        func barTitles() -> [String] { barItem.entries().map { $0.isSeparatorItem ? "-" : barName($0) } }
        func barChoose(_ title: String) {
            guard let entry = barItem.entries().first(where: { barName($0) == title }), let action = entry.action else {
                fatalError("FAILED: The menu bar item's menu has " + title)
            }
            _ = (entry.target as? NSObject)?.perform(action, with: entry)
        }
        check(barState.menuBar && barItem.shown && barItem.tally == ChatTally() && barForward == [true]
              && barTitles() == ["No Open Chats", "-", "Show Shellstar", "New Chat", "Open Folder…", "-", "Settings…", "Quit Shellstar"]
              && barItem.entries().first?.isEnabled == false,
              "The app has an item in the menu bar from the start. With no chat open its menu says so and offers the window, a chat, a folder, Settings and Quit")
        let barChat = barState.terminals.open(try ChatLaunch.make(mode: .new, path: quiet.path, model: large, setup: setup), mode: .new, model: large)
        barChat.begin()
        check(await until { screen(barChat).contains("READY") && barItem.tally == ChatTally(running: 1) }, "The item counts a chat that runs")
        let barQuits = app.quits
        check(barDelegate.windowShouldClose(barWindow) && barQuestions.isEmpty && !barDelegate.applicationShouldTerminateAfterLastWindowClosed(app),
              "With the item in the menu bar the window closes without a question, and the app is not its window")
        barDelegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: barWindow))
        try await Task.sleep(for: .milliseconds(200))
        check(app.quits == barQuits && barChat.running && barState.terminals.chats.count == 1 && !barState.attended && !barState.terminals.busy,
              "Closing the window ends neither the app nor the chat, and the window is no longer kept up to date")
        let barWorking = OpenChat.still(folder: stubborn.path, model: large, phase: .running, title: "Refactor the parser", activity: .working)
        let barWaiting = OpenChat.still(folder: detached.path, model: large, phase: .running, attention: true,
                                        call: ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm test"))
        barState.terminals.add(barWorking)
        barState.terminals.add(barWaiting)
        check(await until { barItem.tally == ChatTally(running: 3, working: 1, waiting: 1) },
              "A chat that works and one that waits are counted while the window is closed")
        let barRows = barItem.entries()
        check(barTitles() == ["Open Chats", barChat.name, barWorking.name, barWaiting.name, "-", "Show Shellstar", "New Chat", "Open Folder…", "-", "Settings…", "Quit Shellstar"]
              && barRows[1].subtitle?.hasPrefix("Running · ") == true && barRows[2].subtitle == "Working · Refactor the parser"
              && barRows[3].subtitle == "Needs attention · approve Bash: npm test"
              && barRows[1 ... 3].allSatisfy { $0.attributedTitle?.containsAttachments == true && $0.title == "\u{FFFC}\t" + barName($0) && $0.image == nil }
              && [barChat, barWorking, barWaiting].map(MenuBarItem.symbol) == ["circle.fill", "circle.fill", "bell.badge.fill"]
              && MenuBarItem.symbol(OpenChat.still(folder: quiet.path, model: large, phase: .ended(0))) == "checkmark.circle"
              && MenuBarItem.symbol(OpenChat.still(folder: quiet.path, model: large, phase: .ended(1))) == "exclamationmark.circle"
              && MenuBarItem.symbol(OpenChat.still(folder: quiet.path, model: large, phase: .starting)) == "circle.dotted",
              "The menu lists the open chats as the sidebar does, each with its mark and what it is doing")
        check(MenuBarItem.detail(OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2810} Tidy the tokens", activity: .working)) == "Working · Tidy the tokens"
              && MenuBarItem.detail(OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2733} 3 files to rename")) == "Running · 3 files to rename"
              && MenuBarItem.detail(OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2733} ")).hasPrefix("Running")
              && MenuBarItem.detail(OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2733} [think] Say hi")) == "Running · [think] Say hi",
              "What a chat is doing is said without the turning mark Claude Code leads its title with")
        let barAsking = OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2733} Fix the login redirect loop",
                                       activity: .waiting(ChatCall(headline: "Claude Code asks for permission", text: "Run npm test -- login?")))
        check(MenuBarItem.detail(barAsking) == "Waiting · Fix the login redirect loop" && MenuBarItem.symbol(barAsking) == "circle.fill",
              "A chat whose program waits, shown in the window, says so in the menu bar rather than that it runs")
        barState.terminals.show(nil)
        let barShows = barForward.count
        barChoose(barWaiting.name)
        check(barForward.count == barShows + 1 && barForward.last == true && barWindows.last === barWindow && barState.attended
              && barState.terminals.shown === barWaiting,
              "Choosing a chat in the menu brings the window back, whatever app is in front, and shows that chat")
        check(barDelegate.applicationShouldTerminate(app) == .terminateCancel && barQuestions == ["Quit and end 3 running chats?"] && barChat.running,
              "Quit still asks about the chats that run")
        let barFronts = app.fronts
        barChoose("Quit Shellstar")
        check(app.quits == barQuits + 1 && app.fronts == barFronts + 1, "Quit in the menu is the app's Quit, which comes forward first: its question would not be seen behind")
        for chat in [barWorking, barWaiting, barChat] { barState.terminals.close(chat) }
        check(await until { !barState.terminals.busy && barItem.tally == ChatTally() } && barTitles().first == "No Open Chats",
              "Closed chats leave the item and its menu")
        // Escape closes nothing here, and a launch that went to Terminal only the window, as the item stays.
        _ = barState.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                          characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
        try await Task.sleep(for: .milliseconds(200))
        check(app.quits == barQuits + 1 && barState.attended, "Escape leaves the window open, with no chat in it too")
        barState.quit()
        try await Task.sleep(for: .milliseconds(200))
        check(app.quits == barQuits + 1 && !barState.attended, "A finished launch closes the window and leaves the app in the menu bar")
        let barCalls = barForward.count
        barChoose("Show Shellstar")
        check(barForward.count == barCalls + 1 && barState.attended, "Show brings the window back")
        barDelegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: barWindow))
        let barReturns = barForward.count
        barState.setMenuBar(false)
        await barState.settled()
        check(await until { !barItem.shown && barForward.count == barReturns + 1 } && !barState.menuBar && !barStore.menuBar && barState.attended,
              "Switching the item off while the window is closed brings the window back: the app is its window again")
        check(!barDelegate.applicationShouldTerminateAfterLastWindowClosed(app), "The small window that closes while this one is hidden doesn't end the app, with the item or without")
        try barStore.setMenuBar(true)
        barState.reload()
        check(await until { barItem.shown } && barState.menuBar, "An item that was switched on elsewhere is taken up when the settings are read again")
        barState.setMenuBar(false)
        await barState.settled()
        barDelegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: barWindow))
        check(await until { app.quits == barQuits + 2 } && barDelegate.applicationShouldTerminateAfterLastWindowClosed(app), "Without the item, closing the window ends the app as before")

        // MARK: What the app says about itself

        // Programs that run in a chat ask macOS for the camera, a folder or another app in this app's name.
        // Without a sentence for it in Info.plist, macOS refuses or ends the program instead of asking.
        guard let plist = NSDictionary(contentsOfFile: "Info.plist") as? [String: Any] else { fatalError("FAILED: Info.plist is read from the repository") }
        let reasons = plist.filter { $0.key.hasSuffix("UsageDescription") }.compactMapValues { $0 as? String }
        let needed = ["NSAppleEvents", "NSCamera", "NSMicrophone", "NSDesktopFolder", "NSDocumentsFolder", "NSDownloadsFolder",
                      "NSRemovableVolumes", "NSNetworkVolumes", "NSLocalNetwork", "NSContacts", "NSCalendarsFullAccess",
                      "NSRemindersFullAccess", "NSPhotoLibrary", "NSBluetoothAlways", "NSLocation"]
        // The local network is the app's own as well: it reaches a model server on another Mac there.
        let local = reasons["NSLocalNetworkUsageDescription"] ?? ""
        check(needed.allSatisfy { reasons[$0 + "UsageDescription"] != nil }
              && reasons.filter { $0.key != "NSLocalNetworkUsageDescription" }.values
                  .allSatisfy { $0.hasPrefix("A program running in Shellstar wants to ") && $0.hasSuffix(".") }
              && local.hasPrefix("Shellstar connects to a model server") && local.contains("programs running in its chats") && local.hasSuffix("."),
              "Info.plist says for each protected thing that a program in a chat asks, not the app itself, and for the local network both")
        // 1.0.10 or a prerelease of it, such as 1.0.10-beta.1, as the updater reads a version. Shellstar.command repeats it.
        let short = plist["CFBundleShortVersionString"] as? String ?? ""
        let menuScript = (try? String(contentsOfFile: "Shellstar.command", encoding: .utf8)) ?? ""
        check(AppVersion(short).map { "\($0.major).\($0.minor).\($0.patch)" } == "1.0.10"
              && (plist["CFBundleVersion"] as? String).flatMap { Int($0) }.map { $0 > 0 } == true
              && menuScript.components(separatedBy: "\n").contains("VERSION=\"\(short)\""),
              "This is version 1.0.10, or a prerelease of it, its build a whole number, and the Terminal menu says the same version")
        check(plist["CFBundleName"] as? String == "Shellstar" && plist["CFBundleDisplayName"] as? String == "Shellstar"
              && plist["CFBundleIdentifier"] as? String == "io.github.scorpio3310.shellstar",
              "The app is Shellstar")

        // MARK: Menus

        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        let menus = MainMenu.make(target: target, action: #selector(Target.run(_:)))
        func items(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) } }
        let all = items(menus.bar)
        func item(_ command: Command) -> NSMenuItem? { all.first { $0.tag == command.rawValue && $0.target === target } }
        func parent(_ command: Command) -> String { menus.bar.items.first { $0.submenu?.items.contains { $0.tag == command.rawValue } == true }?.title ?? "" }
        check(item(.close)?.keyEquivalent == "w" && item(.close)?.keyEquivalentModifierMask == .command && parent(.close) == "File"
              && !all.contains { $0.action == #selector(NSWindow.performClose(_:)) },
              "Command-W is one File command, which closes the chat or the window")
        check(item(.biggerText)?.keyEquivalent == "+" && item(.smallerText)?.keyEquivalent == "-" && item(.defaultText)?.keyEquivalent == "0"
              && [Command.biggerText, .smallerText, .defaultText].allSatisfy { item($0)?.keyEquivalentModifierMask == .command && parent($0) == "View" },
              "Bigger, Smaller and Default Text Size are in the View menu with Command-Plus, Command-Minus and Command-0")
        check(parent(.statusBar) == "View" && item(.statusBar)?.title == "Hide Status Bar" && item(.statusBar)?.keyEquivalent == "/"
              && item(.statusBar)?.keyEquivalentModifierMask == .command, "Hide Status Bar is a View command with Command-Slash, as in Finder")
        check(parent(.keepAwake) == "File" && item(.keepAwake)?.title == "Keep Mac Awake" && item(.keepAwake)?.keyEquivalent == "",
              "Keep Mac Awake is a File command")
        check(parent(.nextChat) == "Window" && parent(.previousChat) == "Window"
              && item(.nextChat)?.keyEquivalentModifierMask == [.command, .option] && item(.previousChat)?.keyEquivalentModifierMask == [.command, .option]
              && item(.nextChat)?.keyEquivalent == "\u{F701}" && item(.previousChat)?.keyEquivalent == "\u{F700}",
              "Show Next Chat and Show Previous Chat are in the Window menu")
        check(all.contains { $0.action == #selector(NSText.copy(_:)) && $0.keyEquivalent == "c" } && all.contains { $0.action == #selector(NSText.paste(_:)) }
              && all.contains { $0.action == #selector(NSText.selectAll(_:)) } && other.view.responds(to: #selector(NSText.copy(_:)))
              && other.view.responds(to: #selector(NSText.paste(_:))) && other.view.responds(to: #selector(NSText.selectAll(_:))),
              "Copy, Paste and Select All go to whoever has the keyboard, and the terminal answers to all three")
    }
}
