//
//  RoomMorphTests.swift
//  Greenroom Rooms: the one shape between the room, the bar and the small G (day 26).
//

import XCTest

final class RoomMorphTests: XCTestCase {
    private let room = RoomMorphRules.End(rect: CGRect(x: 100, y: 100, width: 1180, height: 760), radius: 16)
    private let bar = RoomMorphRules.End(rect: CGRect(x: 500, y: 32, width: 440, height: 48), radius: 24)

    private func shape(_ p: Double, still: Bool = false) -> RoomMorphRules.Shape {
        RoomMorphRules.shape(p, from: room, to: bar, still: still)
    }

    func testItStartsAsTheRoomAndEndsAsThePill() {
        XCTAssertEqual(shape(0).card, room)
        XCTAssertEqual(shape(1).card, bar)
        XCTAssertEqual(shape(0.5).card.rect, CGRect(x: 300, y: 66, width: 810, height: 404))
        XCTAssertEqual(shape(0.5).card.radius, 20)
    }

    func testThePictureStaysWhileTheShapeIsBigAndTheBarComesOverTheLastThird() {
        XCTAssertEqual(shape(0).first, 1)
        XCTAssertEqual(shape(0.4).first, 1)
        XCTAssertEqual(shape(0.625).first, 0.5, accuracy: 0.001)
        XCTAssertEqual(shape(0.85).first, 0, accuracy: 0.001)
        XCTAssertEqual(shape(0.66).last, 0)
        XCTAssertEqual(shape(5.0 / 6).last, 0.5, accuracy: 0.001)
        XCTAssertEqual(shape(1).last, 1)
        XCTAssertEqual(shape(0).ground, 0)
        XCTAssertEqual(shape(1).ground, 1)
    }

    func testTheBarsButtonsAreGoneByHalfWayToTheG() {
        func first(_ p: Double) -> Double { RoomMorphRules.shape(p, from: room, to: bar, lingers: false).first }
        XCTAssertEqual(first(0.25), 0.5, accuracy: 0.001)
        XCTAssertEqual(first(0.5), 0)
    }

    func testReduceMotionOnlyFades() {
        for p in [0, 0.3, 1.0] {
            let at = shape(p, still: true)
            XCTAssertEqual(at.card, room)
            XCTAssertEqual(at.cardOpacity, 1 - p, accuracy: 0.001)
            XCTAssertEqual(at.secondOpacity, p, accuracy: 0.001)
        }
    }

    func testTheSpringArrivesWithoutPassingItsEnd() {
        for (from, to) in [(0.0, 1.0), (1.0, 0.0)] {
            let spring = RoomMorphSpring(from: from, to: to, duration: 0.38)
            var before = from
            for step in 1...100 {
                let now = spring.value(at: 0.38 * Double(step) / 100)
                XCTAssertGreaterThanOrEqual((now - before) * (to - from), -0.000001, "it went back")
                XCTAssertTrue((0...1).contains(now))
                before = now
            }
            XCTAssertEqual(spring.value(at: 0.38), to)
            // What is left just before the end cannot be seen.
            XCTAssertEqual(spring.value(at: 0.379), to, accuracy: 0.005)
        }
    }

    func testTurningRoundHalfWayStartsWhereItIs() {
        let fold = RoomMorphSpring(from: 0, to: 1, duration: 0.38)
        let at = 0.07
        let back = fold.turned(to: 0, at: at)
        XCTAssertEqual(back.value(at: 0), fold.value(at: at), accuracy: 0.000001)
        XCTAssertEqual(back.velocity(at: 0), fold.velocity(at: at), accuracy: 0.000001)
        // It keeps its way a moment, then turns, and ends as the room.
        XCTAssertGreaterThan(back.value(at: 0.01), back.value(at: 0))
        XCTAssertEqual(back.value(at: 0.38), 0)
        for step in 0...100 { XCTAssertTrue((0...1).contains(back.value(at: 0.38 * Double(step) / 100))) }
        // And round again.
        let again = back.turned(to: 1, at: 0.1)
        XCTAssertEqual(again.value(at: 0), back.value(at: 0.1), accuracy: 0.000001)
        XCTAssertEqual(again.value(at: 0.38), 1)
    }

    func testTurnedAfterItLandedItGoesStraightBack() {
        let fold = RoomMorphSpring(from: 0, to: 1, duration: 0.38)
        let back = fold.turned(to: 0, at: 2)
        XCTAssertEqual(back.value(at: 0), 1)
        XCTAssertEqual(back.velocity(at: 0), 0)
        XCTAssertLessThan(back.value(at: 0.05), 1)
    }

    func testThePictureCoversTheCardFromTheTopAndIsNeverStretched() {
        let picture = CGSize(width: 1180, height: 760)
        for card in [CGSize(width: 1180, height: 760), CGSize(width: 440, height: 48), CGSize(width: 60, height: 60)] {
            let rect = RoomMorphRules.fill(picture, in: card)
            XCTAssertEqual(rect.width / rect.height, picture.width / picture.height, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(rect.width, card.width - 0.001)
            XCTAssertGreaterThanOrEqual(rect.height, card.height - 0.001)
            XCTAssertEqual(rect.maxY, card.height, accuracy: 0.001)
            XCTAssertEqual(rect.midX, card.width / 2, accuracy: 0.001)
        }
    }

    func testTheLivePictureKeepsItsShapeInItsView() {
        XCTAssertEqual(RoomMorphRules.board(in: CGRect(x: 10, y: 10, width: 320, height: 300)),
                       CGRect(x: 10, y: 70, width: 320, height: 180))
        XCTAssertEqual(RoomMorphRules.board(in: CGRect(x: 0, y: 0, width: 400, height: 180)),
                       CGRect(x: 40, y: 0, width: 320, height: 180))
    }

    func testOneWindowOnEachDisplayAsBigAsBothPlacesThere() {
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982), other = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let one = RoomMorphRules.windows(room.rect, bar.rect, screens: [laptop, other], room: 80)
        XCTAssertEqual(one, [CGRect(x: 20, y: 0, width: 1340, height: 940)])
        let far = CGRect(x: 2000, y: 40, width: 440, height: 48)
        let two = RoomMorphRules.windows(room.rect, far, screens: [laptop, other], room: 80)
        XCTAssertEqual(two.count, 2)
        for window in two {
            XCTAssertTrue(laptop.contains(window) || other.contains(window))
        }
        XCTAssertTrue(two.contains { $0.contains(far) })
    }
}
