//
//  HelperSetupRender.swift
//
//  Off-screen pictures of the set-up window, for review and for the instructions page:
//  `GreenroomLabHelper --render-cards <dir>` writes `tester-setup-*.png`. The real `HelperSetupView` in a window that is
//  never shown, inside a drawn title bar. No focus is taken.
//
import AppKit
import SwiftUI

@MainActor
enum SetupRender {
    struct Shot {
        var name: String
        var snapshot: SetupSnapshot
        var dark = false
    }

    static var shots: [Shot] {
        var none = SetupSnapshot()
        none.paired = false
        none.deviceName = "Lab Mac 2"
        var partly = none
        partly.permissions = HelperPermissions(screen: false, camera: true, mic: true)
        partly.waiting = .screen
        partly.walking = true
        var optional = none
        optional.permissions = HelperPermissions(screen: true, camera: true, mic: true)
        var waiting = none
        waiting.permissions = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true)
        var code = waiting
        code.pairing = PairingCard(code: "482913", hostName: "Control Room Mac", expiresAt: CardRender.now.addingTimeInterval(292))
        var done = waiting
        done.paired = true
        let light = [
            Shot(name: "tester-setup-none", snapshot: none),
            Shot(name: "tester-setup-partial", snapshot: partly),
            Shot(name: "tester-setup-optional", snapshot: optional),
            Shot(name: "tester-setup-pair", snapshot: waiting),
            Shot(name: "tester-setup-code", snapshot: code),
            Shot(name: "tester-setup-done", snapshot: done),
        ]
        return light + light.map { Shot(name: $0.name + "-dark", snapshot: $0.snapshot, dark: true) }
    }

    /// The one-permission cards, as `tester-ask-<permission>.png`.
    static func renderCards(to directory: URL) throws -> [URL] {
        let tile = NSHostingView(rootView: DragTileView(app: URL(fileURLWithPath: "/usr/local/libexec/greenroomlab/GreenroomLabHelper.app")))
        let tileURL = directory.appendingPathComponent("tester-drag-tile.png")
        guard let tilePNG = png(of: tile, dark: true) else { throw NSError(domain: "SetupRender", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not draw the tile"]) }
        try tilePNG.write(to: tileURL)
        let done = NSHostingView(rootView: PermissionCardView(permission: .accessibility, done: true))
        let doneURL = directory.appendingPathComponent("tester-ask-done.png")
        try png(of: done, dark: false)?.write(to: doneURL)
        return try [tileURL, doneURL] + [false, true].flatMap { dark in
            try SetupPermission.allCases.map { permission in
                let host = NSHostingView(rootView: PermissionCardView(permission: permission).environment(\.colorScheme, dark ? .dark : .light))
                guard let png = png(of: host, dark: dark) else { throw NSError(domain: "SetupRender", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not draw the card"]) }
                let url = directory.appendingPathComponent("tester-ask-\(permission.wireName)\(dark ? "-dark" : "").png")
                try png.write(to: url)
                return url
            }
        }
    }

    static func renderAll(to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try renderCards(to: directory) + shots.map { shot in
            guard let png = png(of: shot) else { throw NSError(domain: "SetupRender", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not draw \(shot.name)"]) }
            let url = directory.appendingPathComponent(shot.name + ".png")
            try png.write(to: url)
            return url
        }
    }

    static func png(of shot: Shot) -> Data? {
        png(of: NSHostingView(rootView: HelperSetupView(snapshot: shot.snapshot, clock: .fixed(CardRender.now))
            .environment(\.colorScheme, shot.dark ? .dark : .light)), dark: shot.dark)
    }

    private static func png<V: View>(of host: NSHostingView<V>, dark: Bool) -> Data? {
        let size = host.fittingSize
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.title = SetupRules.windowTitle
        window.contentView = host
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        // The frame view draws the title bar around the content.
        let target: NSView = host.superview ?? host
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return nil }
        window.appearance?.performAsCurrentDrawingAppearance { target.cacheDisplay(in: target.bounds, to: rep) }
        window.contentView = nil
        return rep.representation(using: .png, properties: [:])
    }
}
