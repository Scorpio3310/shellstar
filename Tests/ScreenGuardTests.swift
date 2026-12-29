import AppKit
import Synchronization

/// No check comes to the screen. A panel, an alert, a window, a page in the browser or a folder in Finder would stand before
/// whoever runs the checks, with their keyboard in it, and the program would wait there for an answer, as one did for
/// eight minutes. The program stops with FAILED instead, and says which check it was.
///
/// The checks' own windows are never ordered in, so one that is, off screen or not, is a mistake.
///
/// NOT CAUGHT: what a shell script starts, what a program in a sandbox or a harness starts, and what is started past
/// Foundation's `Process` (`posix_spawn`, a launchd job). `open` and `osascript` are caught only where `Process` itself
/// starts them. A check that runs such things sees to it itself, or runs in a virtual machine.
enum ScreenGuard {
    /// What was asked for while a check looks at it, instead of stopping the program.
    private static let noted = Mutex<[String]?>(nil)
    /// The last check that passed.
    private static let last = Mutex("")

    // MARK: What the checks do with it

    /// First of all in the program. Where macOS no longer has one of these methods by its name, no check runs.
    @MainActor static func set() {
        for panel in [NSSavePanel.self, NSOpenPanel.self] {
            stop(panel, "runModal", "beginWithCompletionHandler:", "beginSheetModalForWindow:completionHandler:")
        }
        stop(NSAlert.self, "runModal")
        hang(NSAlert.self, "beginSheetModalForWindow:completionHandler:") { _, window in window }
        stop(NSApplication.self, "runModalForWindow:", "beginModalSessionForWindow:", "orderFrontStandardAboutPanelWithOptions:", "activate", "activateIgnoringOtherApps:")
        stop(NSRunningApplication.self, "activateWithOptions:", "activateFromApplication:options:")
        stop(NSWindow.self, "orderFront:", "orderBack:", "orderFrontRegardless", "makeKeyAndOrderFront:")
        for sheet in ["beginSheet:completionHandler:", "beginCriticalSheet:completionHandler:"] { hang(NSWindow.self, sheet) { window, _ in window } }
        stop(NSPopover.self, "showRelativeToRect:ofView:preferredEdge:")
        stop(NSMenu.self, "popUpMenuPositioningItem:atLocation:inView:")
        stop(object_getClass(NSMenu.self)!, "popUpContextMenu:withEvent:forView:", "popUpContextMenu:withEvent:forView:withFont:")
        for workspace in Set([ObjectIdentifier(NSWorkspace.self), ObjectIdentifier(type(of: NSWorkspace.shared))]) {
            stop(unsafeBitCast(workspace, to: AnyClass.self), "openURL:", "openURL:configuration:completionHandler:",
                 "openURLs:withApplicationAtURL:configuration:completionHandler:", "openApplicationAtURL:configuration:completionHandler:",
                 "selectFile:inFileViewerRootedAtPath:", "activateFileViewerSelectingURLs:", "showSearchResultsForQueryString:")
        }
        order()
        programs()
    }
    /// Each check that passes says so here, and nothing may have come up by a way that is not known above.
    @MainActor static func passed(_ label: String) {
        last.withLock { $0 = label }
        // Not `NSApplication.shared`: a check that needs none is given none.
        guard let app = NSApp else { return }
        // As NSWindow itself has it: the browser's window for its pages says that it is in view and never is.
        typealias Seen = @convention(c) (NSWindow, Selector) -> Bool
        let selector = #selector(getter: NSWindow.isVisible), seen = unsafeBitCast(class_getMethodImplementation(NSWindow.self, selector), to: Seen.self)
        if let window = app.windows.first(where: { seen($0, selector) }) { met("\(type(of: window)) “\(window.title)”") }
    }
    /// What `work` would have shown. Nothing of it is.
    static func noting(_ work: () throws -> Void) rethrows -> [String] {
        noted.withLock { $0 = [] }
        defer { noted.withLock { $0 = nil } }
        try work()
        return noted.withLock { $0 ?? [] }
    }

    /// The windows over which alerts and sheets would have come while `work` went on, in their order. Nothing of it is shown.
    @MainActor static func hanging(_ work: @MainActor () async throws -> Void) async rethrows -> [NSWindow] {
        noted.withLock { $0 = [] }
        hung = []
        defer { noted.withLock { $0 = nil }; hung = [] }
        try await work()
        return hung
    }
    @MainActor private(set) static var hung: [NSWindow] = []

    // MARK: How

    private static func met(_ what: String) {
        let looking = noted.withLock { notes in
            notes?.append(what)
            return notes != nil
        }
        if looking { return }
        let from = Thread.callStackSymbols.compactMap(named).first { $0.contains("Tests.") && !$0.contains("ScreenGuard") }
        let why = "a check would bring \(what) to this Mac's screen" + (from.map { ", in \($0)" } ?? "") + ", after “\(last.withLock { $0 })”"
        guard Thread.isMainThread else {
            print("FAILED: \(why)")
            fflush(stdout)
            exit(1)
        }
        MainActor.assumeIsolated { Tests.halt(why) }
    }
    /// The function of a line of the stack, as it is written in Swift.
    private static func named(_ line: String) -> String? {
        typealias Demangle = @convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
        let words = line.split(separator: " ")
        guard let symbol = words.first(where: { $0.hasPrefix("$s") }).map(String.init),
              let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle"),
              let name = unsafeBitCast(found, to: Demangle.self)(symbol, symbol.utf8.count, nil, nil, 0) else { return nil }
        defer { free(name) }
        return String(cString: name)
    }

    /// Any of these methods: what it is asked with is not looked at, and nil, false or Cancel is the answer while a check
    /// looks at it.
    private static func stop(_ owner: AnyClass, _ names: String...) {
        for name in names {
            let own: @convention(block) (AnyObject) -> Int = { met("\(($0 as? AnyClass) ?? type(of: $0)) (\(name))"); return 0 }
            _ = put(imp_implementationWithBlock(own), in: owner, name)
        }
    }
    /// One that comes up over a window, which is written down with it.
    private static func hang(_ owner: AnyClass, _ name: String, over: @escaping (AnyObject, AnyObject?) -> AnyObject?) {
        let own: @convention(block) (AnyObject, AnyObject?, UnsafeRawPointer?) -> Int = { one, other, _ in
            nonisolated(unsafe) let window = over(one, other)
            MainActor.assumeIsolated { if let window = window as? NSWindow { hung.append(window) } }
            met("\(type(of: one)) (\(name))")
            return 0
        }
        _ = put(imp_implementationWithBlock(own), in: owner, name)
    }
    /// A window is ordered out through the same method, and that is always right.
    private static func order() {
        typealias Order = @convention(c) (NSWindow, Selector, Int, Int) -> Void
        let name = "orderWindow:relativeTo:", selector = NSSelectorFromString(name), before = original(NSWindow.self, name)
        let own: @convention(block) (NSWindow, Int, Int) -> Void = { window, place, other in
            if place == NSWindow.OrderingMode.out.rawValue { return unsafeBitCast(before, to: Order.self)(window, selector, place, other) }
            met("\(type(of: window)) (\(name))")
        }
        _ = put(imp_implementationWithBlock(own), in: NSWindow.self, name)
    }
    private static func programs() {
        typealias Launch = @convention(c) (Process, Selector, UnsafeMutableRawPointer?) -> Bool
        let task: AnyClass = type(of: Process()), name = "launchAndReturnError:", selector = NSSelectorFromString(name), before = original(task, name)
        let own: @convention(block) (Process, UnsafeMutableRawPointer?) -> Bool = { process, error in
            if let program = process.executableURL?.lastPathComponent, ["open", "osascript"].contains(program) {
                met("what `\(program)` opens")
                return true
            }
            return unsafeBitCast(before, to: Launch.self)(process, selector, error)
        }
        _ = put(imp_implementationWithBlock(own), in: task, name)
    }
    private static func original(_ owner: AnyClass, _ name: String) -> IMP {
        guard let method = class_getInstanceMethod(owner, NSSelectorFromString(name)) else { missing(owner, name) }
        return method_getImplementation(method)
    }
    private static func put(_ own: IMP, in owner: AnyClass, _ name: String) {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(owner, selector) else { missing(owner, name) }
        class_replaceMethod(owner, selector, own, method_getTypeEncoding(method))
        guard class_getMethodImplementation(owner, selector) == own else { missing(owner, name) }
    }
    private static func missing(_ owner: AnyClass, _ name: String) -> Never {
        print("FAILED: the checks can't keep \(owner) from the screen: \(name)")
        fflush(stdout)
        exit(1)
    }
}

// MARK: Its own checks

/// `ScreenGuard.set` has made sure of each method before
/// this runs, so nothing here can show itself.
extension Tests {
    static func screenGuard() async throws {
        let page = URL(string: "https://example.invalid/")!, folder = fm.temporaryDirectory
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 60), styleMask: .titled, backing: .buffered, defer: true)
        let app = NSApplication.shared
        let met = ScreenGuard.noting {
            _ = NSOpenPanel().runModal()
            _ = NSSavePanel().runModal()
            NSOpenPanel().begin { _ in }
            NSSavePanel().beginSheetModal(for: window) { _ in }
            _ = NSAlert().runModal()
            NSAlert().beginSheetModal(for: window) { _ in }
        }
        check(met.count == 6, "A panel or an alert of a check stops the program before it shows, alone and as a sheet: \(met)")
        let windows = ScreenGuard.noting {
            window.orderFront(nil)
            window.orderBack(nil)
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
            window.order(.above, relativeTo: 0)
            window.beginSheet(NSWindow()) { _ in }
            app.orderFrontStandardAboutPanel(options: [:])
            _ = NSRunningApplication.current.activate(options: [])
            _ = NSMenu().popUp(positioning: nil, at: .zero, in: nil)
        }
        check(windows.count == 9 && !window.isVisible, "So does a window that comes up, a menu, and an app that comes to the front: \(windows)")
        // The checks' own application object writes down that it was asked to come forward, and stays where it is.
        let asked = (app as? TestApp)?.fronts
        let still = ScreenGuard.noting {
            app.activate()
            app.activate(ignoringOtherApps: true)
        }
        check(app is TestApp ? still.isEmpty && (app as? TestApp)?.fronts == asked.map { $0 + 2 } : still.count == 2, "The checks' application stays behind: \(still)")
        let opened = ScreenGuard.noting {
            _ = NSWorkspace.shared.open(page)
            NSWorkspace.shared.open(page, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            NSWorkspace.shared.open([page], withApplicationAt: folder, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            NSWorkspace.shared.openApplication(at: folder, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            NSWorkspace.shared.activateFileViewerSelecting([folder])
            _ = NSWorkspace.shared.selectFile(folder.path, inFileViewerRootedAtPath: "")
        }
        check(opened.count == 6, "Nor is a page, an app or a folder opened: \(opened)")
        let programs = try ScreenGuard.noting {
            for program in ["/usr/bin/open", "/usr/bin/osascript"] {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: program)
                process.arguments = ["--no-such-word"]
                try process.run()
            }
        }
        check(programs.count == 2, "Also not by a program that does it: \(programs)")
        let quiet = try ScreenGuard.noting {
            window.orderOut(nil)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
            try process.run()
            process.waitUntilExit()
        }
        check(quiet.isEmpty, "Other programs run, and a window is ordered out: \(quiet)")

        // The program itself, asked to show an alert.
        let process = Process(), pipe = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.environment = ProcessInfo.processInfo.environment.merging(["SHELLSTAR_TEST_ONLY": "screen", "SHELLSTAR_SCREEN_PROBE": "alert"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let said = await Task.detached { String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }.value
        process.waitUntilExit()
        let line = said.split(separator: "\n").first { $0.contains("FAILED") }.map(String.init) ?? said
        check(process.terminationStatus != 0 && line.contains("NSAlert (runModal)") && line.contains("screenProbe") && line.contains("after “The check before it”") && !said.contains("WENT ON"),
              "The program stops there, and names the check: \(line)")
    }
    static func screenProbe() {
        check(true, "The check before it")
        _ = NSAlert().runModal()
        print("WENT ON")
    }
}
