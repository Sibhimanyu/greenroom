//
//  RoomsSettingsRowParts.swift
//  Greenroom Rooms
//
//  Two small pieces of Settings' rows: the highlight under the pointer and the microphone's level.
//

import SwiftUI

/// The highlight of a row under the pointer: white on sand, sand on a white card.
struct RoomsRowHover: ViewModifier {
    var fill = Brand.surface
    @State private var inside = false
    func body(content: Content) -> some View {
        content
            .background(inside ? fill : Color.clear, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .onHover { inside = $0 }
    }
}

/// Five bars that rise with your voice.
struct RoomsMicLevel: View {
    @ObservedObject var meter: RoomsSettingsMeter
    private static let shape: [Double] = [0.5, 0.85, 0.65, 1, 0.55]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Self.shape.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2).fill(Brand.live)
                    .frame(width: 4, height: max(4, 18 * Self.shape[i] * meter.level))
            }
        }
        .frame(height: 18)
        .animation(.linear(duration: 0.1), value: meter.level)
        .accessibilityHidden(true)
    }
}
