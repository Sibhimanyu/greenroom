//
//  HomeMicBar.swift
//  Greenroom
//
//  The slim microphone bar under Home's live preview (studio-recording R27): a mic glyph, the device's name
//  and a thin level meter. `MicBarView` is plain values, so it renders off screen; `LiveMicBar` feeds it from
//  the app's one `MicLevelMonitor` at the bar's own rate (`MicBarRules.updateInterval`, 20 Hz), so Home does
//  not redraw with every audio buffer. What it says and when it listens is decided by `MicBarRules`.
//
import Combine
import SwiftUI

struct MicBarView: View {
    let face: MicBarRules.Face
    let deviceName: String
    var level: Double = 0
    var peak: Double = 0

    static let height: CGFloat = 16

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: face == .muted ? "mic.slash" : face == .noMicrophone ? "mic.slash" : "mic")
                .font(.system(size: 11))
                .foregroundStyle(face == .noMicrophone || face == .needsPermission ? Brand.netText : Color.secondary)
                .frame(width: 14)
            Text(MicBarRules.caption(face: face, deviceName: deviceName))
                .font(.system(size: 11))
                .foregroundStyle(face == .noMicrophone || face == .needsPermission ? Brand.netText : Color.secondary)
                .lineLimit(1).truncationMode(.middle)
                .layoutPriority(1)
            track
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone")
        .accessibilityValue(MicBarRules.caption(face: face, deviceName: deviceName))
    }

    /// The thin meter: Brand.green, amber while it clips; the peak mark is a hairline. Empty unless listening.
    private var track: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                if face == .listening {
                    Capsule().fill(MicBarRules.clipping(level) ? Brand.net : Brand.green)
                        .frame(width: max(3, w * level))
                    Capsule().fill(Color.primary.opacity(0.45))
                        .frame(width: 2, height: 6)
                        .offset(x: max(0, min(w - 2, w * peak - 1)))
                }
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity)
        }
        .frame(minWidth: 40)
    }
}

/// Listens to the monitor at the bar's own rate. The monitor is nil until Home first listens.
struct LiveMicBar: View {
    let face: MicBarRules.Face
    let deviceName: String
    let monitor: MicLevelMonitor?

    var body: some View {
        if let monitor {
            Live(face: face, deviceName: deviceName, monitor: monitor)
        } else {
            MicBarView(face: face, deviceName: deviceName)
        }
    }

    private struct Live: View {
        let face: MicBarRules.Face
        let deviceName: String
        @ObservedObject var monitor: MicLevelMonitor
        @State private var level = 0.0
        @State private var peak = MicBarRules.Peak()

        var body: some View {
            MicBarView(face: face, deviceName: deviceName, level: level, peak: peak.value)
                .animation(.linear(duration: MicBarRules.updateInterval), value: level)
                .onReceive(monitor.$level.throttle(for: .seconds(MicBarRules.updateInterval),
                                                   scheduler: RunLoop.main, latest: true)) { value in
                    level = monitor.isRunning ? value : 0
                    peak.update(level: level, at: ProcessInfo.processInfo.systemUptime)
                }
        }
    }
}
