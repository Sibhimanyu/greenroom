//
//  RoomsCode.swift
//  Greenroom Rooms
//
//  The place a link's code takes while the link is on its way.
//

import SwiftUI

/// Soft squares where the code will be, breathing slowly; still with Reduce Motion, and while its window
/// cannot be seen.
struct RoomsCodePlaceholder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoomsWhileSeen { seen in
            TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion || !seen)) { context in
                let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                Canvas { canvas, size in
                    let count = 7
                    let gap: CGFloat = 4
                    let side = (size.width - gap * CGFloat(count - 1)) / CGFloat(count)
                    for row in 0..<count {
                        for column in 0..<count {
                            let wave = (sin(time * 2.2 - Double(row + column) * 0.45) + 1) / 2
                            let rect = CGRect(x: CGFloat(column) * (side + gap), y: CGFloat(row) * (side + gap),
                                              width: side, height: side)
                            canvas.opacity = 0.45 + 0.55 * wave
                            canvas.fill(Path(roundedRect: rect, cornerRadius: side / 4), with: .color(Brand.line))
                        }
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Getting the link")
    }
}
