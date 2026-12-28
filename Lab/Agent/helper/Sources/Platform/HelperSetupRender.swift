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
        var snapshot: SetupSnapshot
        var editing = false
    }

    static var shots: [Shot] {
        var none = SetupSnapshot()
        none.paired = false
        none.deviceName = "Lab Mac 2"
        var partly = none
        partly.permissions = HelperPermissions(screen: false, camera: true, mic: true)
        partly.waiting = .screen
        partly.walking = true
        var asking = none
        asking.waiting = .camera
        asking.walking = true
        var repair = none
        repair.permissions = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true)
        repair.waiting = .inputMonitoring
        var optional = none
        optional.permissions = HelperPermissions(screen: true, camera: true, mic: true)
        var restarting = partly
        restarting.restarting = true
        var waiting = none
        waiting.permissions = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true)
        var long = waiting
        long.deviceName = CardRender.longName
        var code = waiting
        code.pairing = PairingCard(code: "482913", hostName: "Control Room Mac", expiresAt: CardRender.now.addingTimeInterval(292))
        var wrong = code
        wrong.pairing?.triesLeft = 2
        wrong.pairing?.hostName = CardRender.longName
        var paired = code
        paired.pairing?.phase = .paired
        var expired = code
        expired.pairing?.phase = .closed
        var done = waiting
        done.paired = true
        return [
            Shot(name: "tester-setup-none", snapshot: none),
            Shot(name: "tester-setup-asking", snapshot: asking),
            Shot(name: "tester-setup-partial", snapshot: partly),
            Shot(name: "tester-setup-restarting", snapshot: restarting),
            Shot(name: "tester-setup-repair", snapshot: repair),
            Shot(name: "tester-setup-optional", snapshot: optional),
            Shot(name: "tester-setup-pair", snapshot: waiting),
            Shot(name: "tester-setup-pair-long", snapshot: long),
            Shot(name: "tester-setup-pair-editing", snapshot: waiting, editing: true),
            Shot(name: "tester-setup-expired", snapshot: expired),
            Shot(name: "tester-setup-code", snapshot: code),
            Shot(name: "tester-setup-code-wrong", snapshot: wrong),
            Shot(name: "tester-setup-paired", snapshot: paired),
            Shot(name: "tester-setup-done", snapshot: done),
        ]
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
            try write(shot.name, NSHostingView(rootView: HelperSetupView(snapshot: shot.snapshot, clock: .fixed(CardRender.now),
                                                                         startsEditing: shot.editing)), to: directory)
        }
    }

    private static func write<V: View>(_ name: String, _ host: NSHostingView<V>, to directory: URL) throws -> [URL] {
        let size = host.fittingSize
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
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
