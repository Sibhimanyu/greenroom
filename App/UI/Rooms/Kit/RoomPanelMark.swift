//
//  RoomPanelMark.swift
//  Greenroom Rooms
//
//  The small mark that stands for the Recording panel in a drawing (day 28).
//

import SwiftUI

/// The Recording panel in a tile: the picture, then the layouts and a switch; side by side where the box is wide.
struct RoomPanelMark: View {
    var body: some View {
        GeometryReader { space in
            let w = space.size.width, h = space.size.height
            let wide = w > h * 1.15
            let gap = max(1, min(w, h) * 0.07)
            let inner = CGSize(width: w - gap * 2, height: h - gap * 2)
            let picture = wide ? CGSize(width: inner.width * 0.6, height: min(inner.height, inner.width * 0.6 * 9 / 16))
                : CGSize(width: inner.width, height: min(inner.width * 9 / 16, inner.height * 0.45))
            let all = wide ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(spacing: gap))
            all {
                RoundedRectangle(cornerRadius: 2).fill(Brand.act).frame(width: picture.width, height: picture.height)
                VStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: gap) {
                            ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 1.5).fill(Brand.quietDeep) }
                        }
                        // Flat, as the layouts\u{2019} buttons are.
                        .frame(maxHeight: max(2, h * 0.1))
                    }
                    Capsule().fill(Brand.quietDeep).frame(height: max(2, gap))
                }
            }
            .padding(gap)
            .frame(width: w, height: h)
            .background(Brand.surface)
        }
    }
}
