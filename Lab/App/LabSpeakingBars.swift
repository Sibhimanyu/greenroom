//
//  LabSpeakingBars.swift
//
//  Three bars that move while a tester speaks (DESIGN.md: Brand green; still under Reduce Motion).
//
import SwiftUI

struct LabSpeakingBars: View {
    let speaking: Bool
    let reduceMotion: Bool
    /// White on a filled control.
    var color = LabColor.live

    var body: some View {
        if speaking {
          TimelineView(.periodic(from: .now, by: 0.18)) { context in
            let phase = !reduceMotion ? Int(context.date.timeIntervalSinceReferenceDate / 0.18) : 0
            let heights = LabTileSpeechRules.barHeights(speaking: speaking, phase: phase)
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(color).frame(width: 2.5, height: heights[i])
                }
            }
            .frame(width: 12, height: 14)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: phase)
          }
          .accessibilityHidden(true)
        }
    }
}
