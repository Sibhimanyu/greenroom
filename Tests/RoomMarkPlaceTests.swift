//
//  RoomMarkPlaceTests.swift
//  GreenroomTests
//
//  A reaction is never cut by the edge of a picture that is cropped to fill (`RoomMarkPlace`).
//

import CoreGraphics
import XCTest

final class RoomMarkPlaceTests: XCTestCase {
    private let alone = CGRect(x: 0, y: 0, width: 1, height: 1)
    private let three = [CGRect(x: 0.02, y: 0.25, width: 0.3, height: 0.5),
                         CGRect(x: 0.35, y: 0.25, width: 0.3, height: 0.5),
                         CGRect(x: 0.68, y: 0.25, width: 0.3, height: 0.5)]
    /// Wider than 16:9, taller, and exactly 16:9.
    private let frames = [CGSize(width: 1100, height: 500), CGSize(width: 800, height: 600),
                          CGSize(width: 960, height: 540)]

    func testOnePersonAndThreeStayInTheFrame() {
        for frame in frames {
            let inside = CGRect(origin: .zero, size: frame).insetBy(dx: RoomMarkPlace.clear, dy: RoomMarkPlace.clear)
            for tile in [alone] + three {
                let place = RoomMarkPlace.place(tile: tile, in: RoomPictureSeen(frame: frame))
                XCTAssertFalse(place.isEmpty)
                XCTAssertTrue(inside.insetBy(dx: -0.01, dy: -0.01).contains(place), "\(frame) \(tile) \(place)")
            }
        }
    }

    func testTheCutSidesOfATallFrameAreLeftOut() {
        // 800 by 600: the picture is 1066.7 wide, 133.3 cut at each side.
        let frame = CGSize(width: 800, height: 600)
        XCTAssertEqual(RoomMarkPlace.picture(in: frame).minX, -400.0 / 3, accuracy: 0.01)
        XCTAssertEqual(RoomMarkPlace.place(tile: alone, in: RoomPictureSeen(frame: frame)),
                       CGRect(x: 8, y: 8, width: 784, height: 584))
    }

    func testAnExactFrameKeepsATileWhereItIs() {
        let place = RoomMarkPlace.place(tile: three[1], in: RoomPictureSeen(frame: CGSize(width: 960, height: 540)))
        XCTAssertEqual(place.minX, 336, accuracy: 0.01)
        XCTAssertEqual(place.minY, 135, accuracy: 0.01)
        XCTAssertEqual(place.width, 288, accuracy: 0.01)
        XCTAssertEqual(place.height, 270, accuracy: 0.01)
    }

    func testTheControlBarIsKeptClearOf() {
        let seen = RoomPictureSeen(frame: CGSize(width: 1100, height: 500), covered: 90)
        let place = RoomMarkPlace.place(tile: alone, in: seen)
        XCTAssertEqual(place.maxY, 402, accuracy: 0.01)
        // The program's name is under the bar, so only a little is left off above it.
        XCTAssertEqual(RoomMarkPlace.nameZone(tile: alone, in: seen, place: place), RoomMarkPlace.clear)
    }

    func testTheNameIsKeptClearOfWhereItShows() {
        let seen = RoomPictureSeen(frame: CGSize(width: 960, height: 540))
        let place = RoomMarkPlace.place(tile: alone, in: seen)
        XCTAssertEqual(RoomMarkPlace.nameZone(tile: alone, in: seen, place: place), 540 * 0.16 - 8, accuracy: 0.01)
    }
}
