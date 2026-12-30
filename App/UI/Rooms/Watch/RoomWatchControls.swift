//
//  RoomWatchControls.swift
//  Greenroom Rooms
//
//  What the Watch page is worked with: its key monitor and its thin line.
//

import AppKit
import SwiftUI

/// The page's key monitor. The handler is read when a key comes, so it sees the page as it is then.
final class RoomWatchKeys {
    private var monitor: Any?
    weak var window: NSWindow?

    func start(_ handle: @escaping (NSEvent) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event) ? nil : event }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// A thin line to press or drag along.
struct RoomScrubber: View {
    let time: Double
    let total: Double
    var label = "Position"
    var step = 5.0
    let seek: (Double) -> Void

    private var part: Double { total > 0 ? min(max(time / total, 0), 1) : 0 }

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Brand.quietDeep).frame(height: 5)
                Capsule().fill(Brand.act).frame(width: max(5, space.size.width * part), height: 5)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                seek(min(max(value.location.x / max(space.size.width, 1), 0), 1) * total)
            })
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(part * 100)) percent")
        .accessibilityAdjustableAction { direction in
            seek(min(max(time + (direction == .increment ? step : -step), 0), total))
        }
    }
}
