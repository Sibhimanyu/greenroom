//
//  LabLiveRules.swift
//
//  Full screen while controlling (docs/specs/lab.md R48): when the top bar shows and where the picture goes. Pure: Foundation
//  only; tested in Lab/Tests/LabLiveRulesTests.swift.
//
import Foundation

// MARK: Full screen while controlling (R48)

enum LabFullScreenRules {
    static let barHeight: CGFloat = 44
    static let revealDistance: CGFloat = 4

    /// The bar comes down when the pointer touches the top edge and stays while the pointer is over it. `fromTop` in points.
    static func showsBar(pointerFromTop fromTop: CGFloat, barShown: Bool) -> Bool {
        fromTop <= (barShown ? barHeight + 8 : revealDistance)
    }

    /// Where the tester's screen is drawn: as large as fits at its own shape, centred (black bars around it).
    static func pictureRect(aspect: CGFloat, in size: CGSize) -> CGRect { LabGeometryRules.fit(aspect: aspect, in: size) }
}
