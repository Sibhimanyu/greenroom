import XCTest

final class LabLayoutRulesTests: XCTestCase {
    func testShapes() {
        XCTAssertTrue(LabGridRules.shape(count: 1) == (1, 1))
        XCTAssertTrue(LabGridRules.shape(count: 2) == (2, 1))
        XCTAssertTrue(LabGridRules.shape(count: 3) == (2, 2))
        XCTAssertTrue(LabGridRules.shape(count: 4) == (2, 2))
    }

    func testOneTileKeepsItsAspectAndIsCentred() {
        let area = CGSize(width: 1000, height: 700)
        let p = LabGridRules.place(aspects: [16.0 / 9], in: area)[0]
        XCTAssertEqual(p.picture.width / p.picture.height, 16.0 / 9, accuracy: 0.001)
        // One column: header, picture and controls share the picture's edges.
        XCTAssertEqual(p.header.minX, p.picture.minX); XCTAssertEqual(p.header.maxX, p.picture.maxX)
        XCTAssertEqual(p.controls.minX, p.picture.minX); XCTAssertEqual(p.controls.maxX, p.picture.maxX)
        // Stacked: header over picture over controls.
        XCTAssertEqual(p.header.maxY, p.picture.minY, accuracy: 0.001)
        XCTAssertEqual(p.picture.maxY, p.controls.minY, accuracy: 0.001)
        // Centred: the surplus is symmetric margin.
        XCTAssertEqual(p.column.midX, area.width / 2, accuracy: 0.5)
        XCTAssertLessThanOrEqual(p.column.maxY, area.height)
    }

    func testTheWholeColumnFitsTheCellHeight() {
        // A short window: the picture shrinks so the controls stay on screen.
        let area = CGSize(width: 1200, height: 360)
        for count in 1...4 {
            for p in LabGridRules.place(aspects: Array(repeating: 16.0 / 9, count: count), in: area) {
                XCTAssertLessThanOrEqual(p.column.maxY, p.cell.maxY + 0.001, "count \(count)")
                XCTAssertLessThanOrEqual(p.column.width, p.cell.width + 0.001)
            }
        }
    }

    func testTwoSideBySideAndFourInAGrid() {
        let area = CGSize(width: 1200, height: 800)
        let two = LabGridRules.place(aspects: [16.0 / 9, 16.0 / 9], in: area)
        XCTAssertLessThan(two[0].cell.maxX, two[1].cell.minX)
        XCTAssertEqual(two[0].cell.minY, two[1].cell.minY)
        let four = LabGridRules.place(aspects: Array(repeating: 16.0 / 10, count: 4), in: area)
        XCTAssertEqual(four[0].cell.minY, four[1].cell.minY)
        XCTAssertGreaterThan(four[2].cell.minY, four[0].cell.maxY)
        XCTAssertEqual(four[0].cell.size, four[3].cell.size)
    }

    func testThreeTilesCentreTheLoneLastOne() {
        let area = CGSize(width: 1200, height: 800)
        let three = LabGridRules.place(aspects: [16.0 / 9, 16.0 / 9, 16.0 / 9], in: area)
        XCTAssertEqual(three[2].cell.midX, area.width / 2, accuracy: 0.5)
        XCTAssertGreaterThan(three[2].cell.minY, three[0].cell.maxY)
    }

    func testDifferentAspectsEachKeepTheirOwn() {
        let ps = LabGridRules.place(aspects: [16.0 / 9, 3.0 / 2], in: CGSize(width: 1200, height: 700))
        XCTAssertEqual(ps[0].picture.width / ps[0].picture.height, 16.0 / 9, accuracy: 0.001)
        XCTAssertEqual(ps[1].picture.width / ps[1].picture.height, 3.0 / 2, accuracy: 0.001)
    }

    func testNothingToPlace() {
        XCTAssertTrue(LabGridRules.place(aspects: [], in: CGSize(width: 100, height: 100)).isEmpty)
        XCTAssertTrue(LabGridRules.place(aspects: [1.5], in: .zero).isEmpty)
    }

    func testFocusKeys() {
        XCTAssertEqual(LabGridRules.focusIndex(forKey: 1, tileCount: 2), 0)
        XCTAssertEqual(LabGridRules.focusIndex(forKey: 2, tileCount: 2), 1)
        XCTAssertNil(LabGridRules.focusIndex(forKey: 3, tileCount: 2))
        XCTAssertNil(LabGridRules.focusIndex(forKey: 0, tileCount: 2))
    }

    func testCameraInsetCornersAndNearest() {
        let pic = CGRect(x: 0, y: 0, width: 400, height: 225)
        let br = LabCameraInsetRules.rect(in: pic, cameraAspect: 4.0 / 3, corner: .bottomRight)
        let tl = LabCameraInsetRules.rect(in: pic, cameraAspect: 4.0 / 3, corner: .topLeft)
        XCTAssertEqual(br.width, 96, accuracy: 0.001)
        XCTAssertGreaterThan(br.minX, pic.midX); XCTAssertLessThan(br.maxX, pic.maxX)
        XCTAssertLessThan(tl.maxX, pic.midX); XCTAssertGreaterThanOrEqual(tl.minY, pic.minY)
        XCTAssertEqual(LabCameraInsetRules.nearestCorner(to: CGPoint(x: 30, y: 20), in: pic), .topLeft)
        XCTAssertEqual(LabCameraInsetRules.nearestCorner(to: CGPoint(x: 380, y: 20), in: pic), .topRight)
        XCTAssertEqual(LabCameraInsetRules.nearestCorner(to: CGPoint(x: 30, y: 200), in: pic), .bottomLeft)
        XCTAssertEqual(LabCameraInsetRules.nearestCorner(to: CGPoint(x: 380, y: 200), in: pic), .bottomRight)
        // The default (bottom right) matches the older fixed rule.
        let old = LabGeometryRules.cameraRect(in: pic, cameraAspect: 4.0 / 3)
        XCTAssertEqual(br.minX, old.minX, accuracy: 0.001); XCTAssertEqual(br.minY, old.minY, accuracy: 0.001)
    }

    func testSpeakingBars() {
        XCTAssertTrue(LabTileSpeechRules.isSpeaking(level: 0.5))
        XCTAssertFalse(LabTileSpeechRules.isSpeaking(level: 0.1))
        XCTAssertEqual(LabTileSpeechRules.barHeights(speaking: false, phase: 3), [3, 3, 3])
        XCTAssertEqual(LabTileSpeechRules.barHeights(speaking: true, phase: 0).count, 3)
        XCTAssertNotEqual(LabTileSpeechRules.barHeights(speaking: true, phase: 0), LabTileSpeechRules.barHeights(speaking: true, phase: 1))
    }
}
