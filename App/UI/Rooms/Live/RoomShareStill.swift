//
//  RoomShareStill.swift
//  Greenroom Rooms
//
//  The small picture on the island’s "Share your screen?" card.
//

import ScreenCaptureKit
import SwiftUI

/// A small still of what would be shared, only where macOS already allows it: nothing is asked for, and the picture
/// goes nowhere.
struct RoomShareStill: View {
    let subject: RoomShareCard.Subject
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            subject == .whiteboard ? Color.white : Brand.quiet
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            }
        }
        // Its place is there before the picture is, in the screen\u{2019}s own shape.
        .aspectRatio(shape, contentMode: .fit)
        .task(id: subject) { image = await Self.take(subject) }
    }

    private var shape: CGFloat {
        guard case .screen(let id) = subject,
              let screen = LocalDeviceResolver.activeDisplays().first(where: { $0.id == id }), screen.height > 0
        else { return 1.6 }
        return min(2.4, max(1.3, CGFloat(screen.width) / CGFloat(screen.height)))
    }

    private static func take(_ subject: RoomShareCard.Subject) async -> CGImage? {
        guard subject != .whiteboard, CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        else { return nil }
        let filter: SCContentFilter
        let size: CGSize
        switch subject {
        case .screen(let uuid):
            guard let display = content.displays.first(where: { LocalDeviceResolver.uuid(for: $0.displayID) == uuid })
            else { return nil }
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            size = CGSize(width: display.width, height: display.height)
        case .window(let id):
            guard let window = content.windows.first(where: { String($0.windowID) == id }) else { return nil }
            filter = SCContentFilter(desktopIndependentWindow: window)
            size = window.frame.size
        case .whiteboard: return nil
        }
        guard size.width > 0, size.height > 0 else { return nil }
        let configuration = SCStreamConfiguration()
        configuration.width = 720
        configuration.height = max(1, Int(720 * size.height / size.width))
        configuration.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
