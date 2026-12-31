//
//  RoomsFirstPlaceTests.swift
//

import XCTest

final class RoomsFirstPlaceTests: XCTestCase {
    private let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let visible = CGRect(x: 0, y: 60, width: 1512, height: 890)

    func testClosedOnAnotherDisplayItComesUpInTheMiddleOfTheMainOne() {
        XCTAssertEqual(RoomsFirstPlace.frame(CGRect(x: 1840, y: 77, width: 1270, height: 849), main: main, visible: visible),
                       CGRect(x: 121, y: 81, width: 1270, height: 849))
    }

    func testOnTheMainDisplayItStaysWhereItWas() {
        XCTAssertNil(RoomsFirstPlace.frame(CGRect(x: 40, y: 80, width: 1270, height: 849), main: main, visible: visible))
        // Partly over the edge, mostly here.
        XCTAssertNil(RoomsFirstPlace.frame(CGRect(x: 700, y: 80, width: 1270, height: 849), main: main, visible: visible))
    }

    func testAWindowTooLargeForTheMainDisplayIsMadeToFit() {
        XCTAssertEqual(RoomsFirstPlace.frame(CGRect(x: 1512, y: 0, width: 2560, height: 1400), main: main, visible: visible), visible)
    }
}
