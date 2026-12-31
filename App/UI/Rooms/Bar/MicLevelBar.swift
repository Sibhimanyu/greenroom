//
//  MicLevelBar.swift
//  Greenroom Rooms
//
//  A microphone's level as it is now. The bar reads it itself, so nothing else is redrawn while it moves.
//

import SwiftUI

struct MicLevelBar: View {
    /// 0 to 1; nil while nothing is heard from it.
    let level: () -> Double?
    var appeared: () -> Void = {}
    var left: () -> Void = {}

    var body: some View {
        RoomsWhileSeen { seen in
            if seen {
                TimelineView(.periodic(from: .now, by: 0.15)) { _ in bar(level() ?? 0) }
            } else {
                bar(level() ?? 0)
            }
        }
            .onAppear(perform: appeared)
            .onDisappear(perform: left)
    }

    private func bar(_ level: Double) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Brand.quietDeep)
            Capsule().fill(Brand.live).frame(width: 48 * level)
        }
        .frame(width: 48, height: 6)
        .accessibilityLabel("Level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}
