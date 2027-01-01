//
//  main.swift
//
//  Greenroom Lab session helper. Run by a LaunchAgent in the tester's login session; connects to the grlab
//  service over a Unix socket (PROTOCOL.md section 9) and does what it is told: capture, encode, draw marks,
//  log and inject input, play talk-back.
//
//    GreenroomLabHelper --socket /var/run/greenroomlab/helper.sock
//    GreenroomLabHelper --socket PATH --selftest      synthetic devices, no GUI, prints SELFTEST lines, exits when the socket closes
//    GreenroomLabHelper --socket PATH --this-mac --leave-out-pid PID
//                                             bundled in Greenroom Lab, for the control-room Mac itself (spec R54):
//                                             ends when the socket closes, never touches the LaunchAgent job
//    GreenroomLabHelper --version
//    GreenroomLabHelper --encode-aac IN OUT CHANNELS SAMPLES | --thumbnail VIDEO OUT SECONDS      (the recording's package)
//    GreenroomLabHelper --render-cards DIR            draws every tester-screen card to PNGs in DIR, off-screen (no window, no socket)
//
import AppKit
import Foundation

struct HelperOptions {
    var socket = ProcessInfo.processInfo.environment["GRLAB_HELPER_SOCKET"] ?? "/var/run/greenroomlab/helper.sock"
    var selftest = false
    var version = false
    var renderCards: String?
    var probe = false
    var showSetup = false
    var socketGiven = false
    var thisMac = false
    var leaveOutPID: Int32?

    static func parse(_ args: [String]) -> HelperOptions {
        var o = HelperOptions()
        var it = args.dropFirst().makeIterator()
        while let a = it.next() {
            switch a {
            case "--socket": if let p = it.next() { o.socket = p; o.socketGiven = true }
            case "--permission-probe": o.probe = true
            case "--show-setup": o.showSetup = true
            case "--selftest": o.selftest = true
            case "--this-mac": o.thisMac = true
            case "--leave-out-pid": o.leaveOutPID = it.next().flatMap { Int32($0) }
            case "--version": o.version = true
            case "--render-cards": o.renderCards = it.next()
            default: break
            }
        }
        return o
    }
}

final class HelperReopen: NSObject, NSApplicationDelegate {
    private let open: () -> Void
    init(_ open: @escaping () -> Void) { self.open = open }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        open()
        return false
    }
}

/// Connects, reconnects, and wires a link to a controller.
final class HelperRunner {
    private let options: HelperOptions
    private let platform: HelperPlatform
    private var link: HelperLink?
    private var controller: HelperController?

    init(options: HelperOptions, platform: HelperPlatform) { self.options = options; self.platform = platform }

    /// How long a this-Mac helper tries to reach its agent before it gives up.
    private static let thisMacConnectSeconds = 20

    func start() {
        Thread.detachNewThread { [self] in
            var failed = 0
            while true {
                let link = HelperLink()
                do { try link.connect(path: options.socket) }
                catch {
                    if options.selftest { FileHandle.standardError.write(Data("selftest: cannot connect to \(options.socket)\n".utf8)); exit(2) }
                    failed += 1
                    if platform.thisMac, failed >= Self.thisMacConnectSeconds { exit(1) }
                    Thread.sleep(forTimeInterval: 1)
                    continue
                }
                let controller = HelperController(platform: platform, log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }, send: { [weak link] frame, droppable in
                    link?.send(frame, droppable: droppable) ?? false
                })
                self.link = link
                self.controller = controller
                let closed = DispatchSemaphore(value: 0)
                link.onFrame = { controller.handle($0) }
                link.onClose = { controller.linkClosed(); closed.signal() }
                link.startReading()
                closed.wait()
                if options.selftest { SelftestReport.emit(["event": "link.closed"]); exit(0) }
                if platform.thisMac { exit(0) }     // its agent is gone, or a newer helper took over: never come back
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }
}

// The agent's own converter, run as a program (Media/PackageTools.swift): no socket, no window.
if let code = PackageTools.run(Array(CommandLine.arguments.dropFirst())) { exit(code) }

var options = HelperOptions.parse(CommandLine.arguments)
if options.version { print("GreenroomLabHelper 0.1.13 ipc \(HelperIPC.version)"); exit(0) }
signal(SIGPIPE, SIG_IGN)

// Child of a running helper: what a new process is allowed to do (HelperProbe.fresh).
if options.probe { print(HelperJSON.encode(HelperProbe.current())); exit(0) }
// The bundled copy is a this-Mac helper however it is started: macOS's "Quit & Reopen" gives it no arguments.
let thisMacBundle = ThisMacRules.isThisMacBundle(Bundle.main.bundleIdentifier)
let isThisMac = options.thisMac || thisMacBundle

// `grlab setup` without sudo: ask the helper already running in this login session.
if options.showSetup {
    if isThisMac { exit(1) }     // never the installed helper's job
    if !HelperLaunchJob.launchctl(["kickstart", HelperLaunchJob.target]) { FileHandle.standardError.write(Data("The helper's login job is not loaded.\n".utf8)); exit(1) }
    Thread.sleep(forTimeInterval: 1)
    DistributedNotificationCenter.default().postNotificationName(HelperSetupCoordinator.showNotification, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

if let dir = options.renderCards {
    _ = NSApplication.shared        // SwiftUI's renderer wants the app object to exist; no window is made and no Dock icon (LSUIElement)
    do {
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        let files = try MainActor.assumeIsolated { try CardRender.renderAll(to: url) + SetupRender.renderAll(to: url) + IndicatorRender.renderAll(to: url) }
        files.forEach { print($0.path) }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("render-cards: \(error)\n".utf8))
        exit(1)
    }
}

var thisMacLaunch: ThisMacLaunch?
if isThisMac {
    let key = "thisMac.launch"
    thisMacLaunch = ThisMacRules.launch(socket: options.socketGiven ? options.socket : nil, leaveOutPID: options.leaveOutPID,
                                        stored: options.selftest ? nil : UserDefaults.standard.dictionary(forKey: key) as? [String: String],
                                        alive: { kill($0, 0) == 0 })
    guard let launch = thisMacLaunch else {
        FileHandle.standardError.write(Data("--this-mac needs --socket and --leave-out-pid\n".utf8))
        exit(options.socketGiven || options.leaveOutPID != nil ? 64 : 0)
    }
    if !options.selftest { UserDefaults.standard.set(launch.stored, forKey: key) }
    options.socket = launch.socket
}

if options.selftest {
    HelperRunner(options: options, platform: SyntheticPlatform(thisMac: thisMacLaunch)).start()
    RunLoop.main.run()
} else {
    // Opened by hand or by macOS's "Quit & Reopen" while the LaunchAgent is installed: that job is the one that
    // runs, and it shows its window.
    if !isThisMac, !options.socketGiven, !HelperLaunchJob.startedByLaunchd, HelperLaunchJob.isLoaded {
        HelperLaunchJob.launchctl(["kickstart", HelperLaunchJob.target])
        Thread.sleep(forTimeInterval: 1)
        DistributedNotificationCenter.default().postNotificationName(HelperSetupCoordinator.showNotification, object: nil, userInfo: nil, deliverImmediately: true)
        exit(0)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let platform = RealPlatform(thisMac: thisMacLaunch)
    platform.webBrowser.sweep()     // a test Chrome and profile an earlier run left behind
    let runner = HelperRunner(options: options, platform: platform)
    runner.start()
    platform.permissionSetup.start()
    // Opening the helper's app again while it runs (from Finder) shows the window.
    let reopen = HelperReopen { platform.permissionSetup.openedByPerson() }
    app.delegate = reopen
    withExtendedLifetime(reopen) { app.run() }
}
