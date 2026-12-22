//
//  main.swift
//
//  Greenroom Lab session helper. Run by a LaunchAgent in the tester's login session; connects to the grlab
//  service over a Unix socket (PROTOCOL.md section 9) and does what it is told: capture, encode, draw marks,
//  log and inject input, play talk-back.
//
//    GreenroomLabHelper --socket /var/run/greenroomlab/helper.sock
//    GreenroomLabHelper --socket PATH --selftest      synthetic devices, no GUI, prints SELFTEST lines, exits when the socket closes
//    GreenroomLabHelper --version
//    GreenroomLabHelper --render-cards DIR            draws every tester-screen card to PNGs in DIR, off-screen (no window, no socket)
//
import AppKit
import Foundation

struct HelperOptions {
    var socket = ProcessInfo.processInfo.environment["GRLAB_HELPER_SOCKET"] ?? "/var/run/greenroomlab/helper.sock"
    var selftest = false
    var version = false
    var renderCards: String?

    static func parse(_ args: [String]) -> HelperOptions {
        var o = HelperOptions()
        var it = args.dropFirst().makeIterator()
        while let a = it.next() {
            switch a {
            case "--socket": if let p = it.next() { o.socket = p }
            case "--selftest": o.selftest = true
            case "--version": o.version = true
            case "--render-cards": o.renderCards = it.next()
            default: break
            }
        }
        return o
    }
}

/// Connects, reconnects, and wires a link to a controller.
final class HelperRunner {
    private let options: HelperOptions
    private let platform: HelperPlatform
    private var link: HelperLink?
    private var controller: HelperController?

    init(options: HelperOptions, platform: HelperPlatform) { self.options = options; self.platform = platform }

    func start() {
        Thread.detachNewThread { [self] in
            while true {
                let link = HelperLink()
                do { try link.connect(path: options.socket) }
                catch {
                    if options.selftest { FileHandle.standardError.write(Data("selftest: cannot connect to \(options.socket)\n".utf8)); exit(2) }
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
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }
}

let options = HelperOptions.parse(CommandLine.arguments)
if options.version { print("GreenroomLabHelper 0.1.0 ipc \(HelperIPC.version)"); exit(0) }
signal(SIGPIPE, SIG_IGN)

if let dir = options.renderCards {
    _ = NSApplication.shared        // SwiftUI's renderer wants the app object to exist; no window is made and no Dock icon (LSUIElement)
    do {
        let files = try MainActor.assumeIsolated { try CardRender.renderAll(to: URL(fileURLWithPath: dir, isDirectory: true)) }
        files.forEach { print($0.path) }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("render-cards: \(error)\n".utf8))
        exit(1)
    }
}

if options.selftest {
    HelperRunner(options: options, platform: SyntheticPlatform()).start()
    RunLoop.main.run()
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let platform = RealPlatform()
    let runner = HelperRunner(options: options, platform: platform)
    runner.start()
    app.run()
}
