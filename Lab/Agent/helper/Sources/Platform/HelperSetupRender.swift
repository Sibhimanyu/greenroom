//
//  HelperSetupRender.swift
//
//  Off-screen pictures of the set-up window, for review and for the instructions page:
//  `GreenroomLabHelper --render-cards <dir>` writes `tester-setup-*.png`, `tester-ask-*.png` and `tester-drag-tile.png`,
//  each at 2x and (`-1x`) at 1x. The real views in a window that is never shown, inside its title bar. No focus is taken.
//
import AppKit
import SwiftUI

@MainActor
enum SetupRender {
    struct Shot {
        var name: String
        var flow: SetupFlow
        var renaming = false
    }

    /// The approved drawings by their numbers (11 and 19 are macOS's password box over 10 and 18: the window beneath
    /// is what is ours), then the states the drawings leave out.
    static var shots: [Shot] {
        let none = HelperPermissions()
        let two = HelperPermissions(camera: true, mic: true)
        let three = HelperPermissions(screen: true, camera: true, mic: true)
        let four = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true)
        let all = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true)
        func facts(_ p: HelperPermissions, lab: String? = nil, denied: Set<SetupPermission> = []) -> SetupFacts {
            SetupFacts(permissions: p, denied: denied, lab: lab, labKnown: true, paired: false, deviceName: "Window desk")
        }
        let lab = "Northside Lab"
        let inLab = facts(all, lab: lab)
        func page(_ page: SetupPage, _ f: SetupFacts) -> SetupFlow { .showing(page, facts: f) }
        let ends = CardRender.now.addingTimeInterval(581)
        var restarting = page(.permission(.screen), facts(two))
        restarting.restarting = true
        var mac = page(.ready, facts(all))
        mac.thisMac = true
        var long = inLab
        long.deviceName = CardRender.longName
        long.lab = CardRender.longName
        return [
            Shot(name: "01-name", flow: page(.name, facts(none))),
            Shot(name: "02-camera", flow: page(.permission(.camera), facts(none))),
            Shot(name: "03-microphone", flow: page(.permission(.microphone), facts(HelperPermissions(camera: true)))),
            Shot(name: "04-screen-recording", flow: page(.permission(.screen), facts(two))),
            Shot(name: "05-screen-recording-done", flow: page(.screenDone, facts(three))),
            Shot(name: "06-accessibility", flow: page(.permission(.accessibility), facts(three))),
            Shot(name: "07-input-monitoring", flow: page(.permission(.inputMonitoring), facts(four))),
            Shot(name: "08-add-to-lab", flow: page(.addToLab, facts(all))),
            Shot(name: "09-code", flow: .showing(.code, facts: facts(all), codeEnds: ends)),
            Shot(name: "10-join-question", flow: .showing(.question, facts: facts(all), claimed: lab)),
            Shot(name: "11-join-password", flow: .showing(.question, facts: facts(all), claimed: lab, busy: true)),
            Shot(name: "12-ready", flow: page(.ready, inLab)),
            Shot(name: "13-later", flow: page(.later, facts(all))),
            Shot(name: "14-permission-refused", flow: page(.refused(.camera), facts(none, denied: [.camera]))),
            Shot(name: "15-offline", flow: page(.problem(.offline), facts(all))),
            Shot(name: "16-code-expired", flow: .showing(.expired, facts: facts(all))),
            Shot(name: "17-opened-again", flow: page(.overview, inLab)),
            Shot(name: "18-leave-question", flow: .showing(.overview, facts: inLab, leaving: true)),
            Shot(name: "19-leave-password", flow: .showing(.overview, facts: inLab, leaving: true, busy: true)),
            Shot(name: "20-permission-lost-later", flow: page(.lost(.screen), facts(HelperPermissions(camera: true, mic: true, accessibility: true, input: true), lab: lab))),
            Shot(name: "extra-restarting", flow: restarting),
            Shot(name: "extra-code-quiet", flow: .showing(.code, facts: facts(all), codeEnds: ends, note: SetupFlow.serverQuiet)),
            Shot(name: "extra-password-refused", flow: .showing(.question, facts: facts(all), claimed: lab, note: SetupFlow.needsPassword)),
            Shot(name: "extra-busy-terminal", flow: page(.problem(.busy), facts(all))),
            Shot(name: "extra-left-not-told", flow: .showing(.later, facts: facts(all), note: SetupFlow.notTold)),
            Shot(name: "extra-questions", flow: page(.questions, facts(all))),
            Shot(name: "extra-questions-waiting", flow: .showing(.questions, facts: facts(all), busy: true)),
            Shot(name: "extra-renaming", flow: page(.overview, inLab), renaming: true),
            Shot(name: "extra-long-names", flow: page(.overview, long)),
            Shot(name: "extra-this-mac-ready", flow: mac),
        ].map { $0 }
    }

    /// The one-permission cards (`tester-ask-*`) and the drag tile.
    static func renderCards(to directory: URL) throws -> [URL] {
        let app = URL(fileURLWithPath: "/usr/local/libexec/greenroomlab/GreenroomLabHelper.app")
        var out = try write("tester-drag-tile", NSHostingView(rootView: DragTileView(app: app)), to: directory)
        out += try write("tester-ask-done", NSHostingView(rootView: PermissionCardView(permission: .accessibility, done: true)), to: directory)
        out += try write("tester-ask-restarting", NSHostingView(rootView: PermissionCardView(permission: .screen, restarting: true)), to: directory)
        for permission in SetupPermission.allCases {
            out += try write("tester-ask-\(permission.wireName)", NSHostingView(rootView: PermissionCardView(permission: permission)), to: directory)
        }
        return out
    }

    static func renderAll(to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try renderCards(to: directory) + shots.flatMap { shot in
            try write("tester-setup-" + shot.name, NSHostingView(rootView: HelperSetupView(flow: shot.flow, clock: .fixed(CardRender.now),
                                                                                          startsRenaming: shot.renaming)), to: directory)
        }
    }

    private static func write<V: View>(_ name: String, _ host: NSHostingView<V>, to directory: URL) throws -> [URL] {
        let size = host.fittingSize
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = SetupRules.windowTitle
        window.contentView = host
        HelperLook.dress(window)
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        defer { window.contentView = nil }
        // The frame view draws the title bar around the content.
        let target: NSView = host.superview ?? host
        return try [(2, ""), (1, "-1x")].map { scale, suffix in
            let bounds = target.bounds
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * scale, pixelsHigh: Int(bounds.height) * scale,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
                throw NSError(domain: "SetupRender", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not draw \(name)"])
            }
            rep.size = bounds.size
            window.appearance?.performAsCurrentDrawingAppearance {
                // The window's own white, which `cacheDisplay` leaves out.
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                HelperLook.surface.setFill()
                NSBezierPath(rect: CGRect(origin: .zero, size: bounds.size)).fill()
                NSGraphicsContext.restoreGraphicsState()
                target.cacheDisplay(in: bounds, to: rep)
            }
            guard let png = rep.representation(using: .png, properties: [:]) else {
                throw NSError(domain: "SetupRender", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not encode \(name)"])
            }
            let url = directory.appendingPathComponent(name + suffix + ".png")
            try png.write(to: url)
            return url
        }
    }
}
