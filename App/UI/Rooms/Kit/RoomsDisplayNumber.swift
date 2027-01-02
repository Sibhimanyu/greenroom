//
//  RoomsDisplayNumber.swift
//  Greenroom Rooms
//
//  A display's number in its honey box: one view, so the display, the island and Displays always match.
//

import SwiftUI

struct RoomsDisplayMark: View {
    let number: Int
    let side: CGFloat
    /// False: dark, for a display that waits its turn.
    var honey = true

    var body: some View {
        Text("\(number)")
            .font(.system(size: side * 0.625, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
            .foregroundStyle(honey ? Brand.ink : Brand.onAct)
            .frame(width: side, height: side)
            .background(honey ? Brand.honey : Brand.island.opacity(0.85),
                        in: RoundedRectangle(cornerRadius: side * 0.15))
    }
}
