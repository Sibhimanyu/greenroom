//
//  RoomsFitsHeight.swift
//  Greenroom Rooms
//
//  A list that scrolls only past a height: as tall as what is in it until then.
//

import SwiftUI

/// Takes one `ScrollView`, whose ideal height is that of what it holds.
struct RoomsFitsHeight: Layout {
    var atMost = CGFloat.infinity
    /// Gives up height to what is around it, keeping `atLeast` (or all it holds, if that is less).
    var yields = false
    var atLeast: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let list = subviews.first else { return .zero }
        let ideal = list.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let tall = min(ideal.height, atMost)
        let width = proposal.width ?? ideal.width
        guard yields else { return CGSize(width: width, height: tall) }
        let floor = min(tall, atLeast)
        return CGSize(width: width, height: max(floor, min(tall, proposal.height ?? floor)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
