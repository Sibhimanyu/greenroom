import XCTest

/// Where a video was taken is blanked, and nothing moves.
final class RoomVideoPlaceTests: XCTestCase {

    private func box(_ type: String, _ body: Data = Data()) -> Data {
        let size = UInt32(body.count + 8)
        return Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: size >> $0) })
            + type.data(using: .isoLatin1)! + body
    }
    private func number(_ n: UInt8) -> Data { Data([0, 0, 0, n]) }
    private func said(_ data: Data, _ text: String) -> Bool { data.range(of: Data(text.utf8)) != nil }

    private var file: Data {
        let keys = box("keys", number(0) + number(2) + box("mdta", Data("com.apple.quicktime.make".utf8))
            + box("mdta", Data("com.apple.quicktime.location.ISO6709".utf8)))
        let list = box("ilst", box("\u{0}\u{0}\u{0}\u{1}", box("data", Data("AppleMake".utf8)))
            + box("\u{0}\u{0}\u{0}\u{2}", box("data", Data("+12.97+077.59/".utf8))))
        let user = box("udta", box("\u{A9}xyz", Data("+13.08+080.27/".utf8)) + box("loci", Data("Chennai".utf8)) + number(0))
        let movie = box("moov", box("trak", user) + box("meta", box("hdlr", number(0)) + keys + list) + user)
        return box("ftyp", Data("qt  ".utf8)) + box("mdat", Data("+13.08 picture".utf8)) + movie
    }

    func testEveryPlaceIsBlankedAndNothingMoves() {
        let out = RoomVideoPlace.blank(file)
        XCTAssertEqual(out.count, file.count)
        for gone in ["+12.97", "+080.27", "Chennai"] { XCTAssertFalse(said(out, gone), gone) }
        XCTAssertTrue(said(out, "AppleMake"))
        XCTAssertTrue(said(out, "+13.08 picture"), "the picture itself is not read")
        XCTAssertEqual(RoomVideoPlace.blank(out), out)
    }

    func testWhatCannotBeReadIsLeftAsItIs() {
        for odd in [Data(), Data("not a video at all".utf8), box("moov", number(200) + Data("udta".utf8)),
                    box("ftyp") + Data([0, 0, 0, 1, 109, 111, 111, 118, 255, 255, 255, 255, 255, 255, 255, 255])] {
            XCTAssertEqual(RoomVideoPlace.blank(odd), odd)
        }
        // A slice of a larger piece of data is read from its own start.
        let slice = (Data([9, 9, 9]) + file).dropFirst(3)
        XCTAssertEqual(RoomVideoPlace.blank(slice), RoomVideoPlace.blank(file))
    }
}
