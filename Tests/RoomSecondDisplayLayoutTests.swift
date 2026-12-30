import XCTest

final class RoomSecondDisplayLayoutTests: XCTestCase {
    private typealias L = SecondDisplayLayout
    private let sizes = [CGSize(width: 1280, height: 720), CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 900),
                         CGSize(width: 1600, height: 1200), CGSize(width: 1920, height: 1080),
                         CGSize(width: 2560, height: 1080), CGSize(width: 3440, height: 1440),
                         CGSize(width: 3840, height: 2160), CGSize(width: 1080, height: 1920),
                         CGSize(width: 800, height: 1280)]
    private var sets: [[SecondPiece]] {
        // Never the speaker beside the gallery: one of the two has the place.
        (1..<1 << SecondPiece.allCases.count)
            .map { mask in SecondPiece.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element) }
            .filter { !($0.contains(.everyone) && $0.contains(.speaker)) }
    }

    func testEverySetAtEverySizeFitsItsScreen() {
        for size in sizes {
            for pieces in sets {
                for people in [0, 4, 25] {
                    let places = L.arrange(pieces, in: size, people: people).places
                    let what = "\(pieces) \(size) \(people)"
                    XCTAssertEqual(Set(places.keys), Set(pieces), what)
                    let screen = CGRect(origin: .zero, size: size)
                    for (piece, place) in places {
                        XCTAssertTrue(screen.contains(place), "\(what) \(piece) \(place)")
                        XCTAssertGreaterThanOrEqual(place.width, L.smallest[piece]!.width, "\(what) \(piece)")
                        XCTAssertGreaterThanOrEqual(place.height, L.smallest[piece]!.height, "\(what) \(piece) \(place)")
                    }
                    // Equal gaps: two cards side by side or one above the other are exactly one gap apart.
                    let all = Array(places.values)
                    for (i, a) in all.enumerated() {
                        for b in all.dropFirst(i + 1) {
                            XCTAssertFalse(a.intersects(b), what)
                            let across = max(a.minX, b.minX) - min(a.maxX, b.maxX)
                            let down = max(a.minY, b.minY) - min(a.maxY, b.maxY)
                            XCTAssertTrue(across >= L.gap - 0.5 || down >= L.gap - 0.5, "\(what) \(a) \(b)")
                        }
                    }
                }
            }
        }
    }

    func testPicturesLeaveLittleOfTheScreenEmptyAndColumnsShareTopAndBottom() {
        // Panels alone stand in the middle of a very wide screen rather than be made wider than high.
        for size in sizes {
            for pieces in sets where pieces.contains(where: { $0 == .everyone || $0 == .speaker }) {
                let places = L.arrange(pieces, in: size).places
                let covered = places.values.reduce(0) { $0 + $1.width * $1.height }
                // Five pieces have one more gap between them than four.
                XCTAssertGreaterThanOrEqual(covered / (size.width * size.height), pieces.count > 4 ? 0.84 : 0.85,
                                            "\(pieces) \(size)")
                let all = places.values.reduce(CGRect.null) { $0.union($1) }
                XCTAssertEqual(all, CGRect(x: L.margin, y: L.margin, width: size.width - L.margin * 2,
                                           height: size.height - L.margin - L.strip), "\(pieces) \(size)")
            }
        }
    }

    func testWordsKeepAReadableColumn() {
        for size in sizes {
            for pieces in sets {
                let arranged = L.arrange(pieces, in: size)
                for piece in pieces where piece == .chat || piece == .questions {
                    let width = arranged.places[piece]!.width
                    XCTAssertGreaterThanOrEqual(width, L.words.narrowest, "\(pieces) \(size)")
                    if !arranged.stacked && pieces.contains(where: { $0 == .everyone || $0 == .speaker }) {
                        XCTAssertLessThanOrEqual(width, L.words.widest, "\(pieces) \(size)")
                    } else if !arranged.stacked {
                        XCTAssertLessThanOrEqual(width, L.words.alone, "\(pieces) \(size)")
                    }
                }
            }
        }
    }

    /// Day 28: Recording is a tall column, about a third of a 16:9 screen; the gallery takes the rest.
    func testRecordingIsATallColumnAndOnTopWhenUpright() {
        let landscape = [CGSize(width: 1920, height: 1080), CGSize(width: 1440, height: 900), CGSize(width: 2560, height: 1080),
                         CGSize(width: 1280, height: 720)]
        for size in landscape {
            for pieces: [SecondPiece] in [[.everyone, .recording], [.everyone, .recording, .chat], [.recording, .chat],
                                          [.everyone, .recording, .questions, .chat]] {
                let places = L.arrange(pieces, in: size).places
                let recording = places[.recording]!, what = "\(pieces) \(size)"
                XCTAssertEqual(recording.height, size.height - L.margin - L.strip, what)
                XCTAssertLessThanOrEqual(recording.width, recording.height, what)
                XCTAssertGreaterThanOrEqual(recording.width, 340, what)
                // (Two that share a column on a small screen are each shorter than that.)
                for (piece, place) in places where piece != .everyone && place.height > recording.height * 0.6 {
                    XCTAssertLessThanOrEqual(place.width, place.height, what)
                }
                if pieces.contains(.everyone) {
                    XCTAssertEqual(recording.width, max(340, (size.width / 3).rounded()), what)
                    XCTAssertEqual(recording.minX, L.margin, what)
                    XCTAssertLessThan(recording.maxX, places[.everyone]!.minX, what)
                    if let chat = places[.chat] { XCTAssertLessThan(places[.everyone]!.maxX, chat.minX, what) }
                }
            }
        }
        for size in [CGSize(width: 1080, height: 1920), CGSize(width: 800, height: 1280)] {
            for pieces: [SecondPiece] in [[.everyone, .recording], [.everyone, .recording, .chat], [.recording, .chat]] {
                let arranged = L.arrange(pieces, in: size)
                let recording = arranged.places[.recording]!
                XCTAssertTrue(arranged.stacked)
                XCTAssertEqual(recording.minY, L.margin)
                XCTAssertGreaterThanOrEqual(recording.height, (size.height - L.margin - L.strip) * 0.55 - 1, "\(pieces) \(size)")
            }
        }
        // Alone, it has the screen and uses its own wide form.
        XCTAssertEqual(L.arrange([.recording], in: CGSize(width: 1920, height: 1080)).places[.recording]!.width, 1920 - L.margin * 2)
        // Three panels beside it and the gallery: two share a column.
        let four = L.arrange([.everyone, .recording, .questions, .chat], in: CGSize(width: 1920, height: 1080)).places
        XCTAssertEqual(four[.chat]!.height, 1080 - L.margin - L.strip)
        let five = L.arrange([.everyone, .recording, .questions, .list, .chat], in: CGSize(width: 2560, height: 1080)).places
        XCTAssertLessThan(five[.questions]!.maxY, five[.list]!.minY)
        XCTAssertEqual(five[.questions]!.minX, five[.list]!.minX)
    }

    func testANearSquareScreenKeepsItsArrangement() {
        let size = CGSize(width: 1150, height: 1000)   // 1.15
        XCTAssertTrue(L.arrange([.everyone, .chat], in: size, wasStacked: true).stacked)
        XCTAssertFalse(L.arrange([.everyone, .chat], in: size, wasStacked: false).stacked)
        XCTAssertFalse(L.arrange([.everyone, .chat], in: size).stacked)
    }

    // MARK: The Recording panel

    func testDrawingsAreNeverSquashedAndTheCellsStayInTheSpace() {
        for width in stride(from: 270, through: 2600, by: 97) {
            for height in stride(from: 250, through: 1800, by: 83) {
                for count in [0, 2, 3, 5, 6] {
                    let size = CGSize(width: width, height: height)
                    let fit = RecordingFit.fit(count: count, in: size)
                    let what = "\(count) in \(size): \(fit)"
                    XCTAssertEqual(fit.picture.width * 9 / 16, fit.picture.height, accuracy: 0.01, what)
                    XCTAssertLessThanOrEqual(fit.picture.width, size.width, what)
                    guard count > 0 else { continue }
                    XCTAssertGreaterThanOrEqual(fit.drawing, RecordingFit.smallestDrawing, what)
                    let cells = RecordingFit.block(count, columns: fit.columns, drawing: fit.drawing)
                    let across = fit.form == .side ? fit.picture.width + RecordingFit.sideGap + cells.width : cells.width
                    XCTAssertLessThanOrEqual(across, size.width + 1, what)
                    guard !fit.scrolls else { continue }
                    let down = fit.form == .side ? max(cells.height, fit.picture.height + RecordingFit.above)
                        : cells.height + fit.picture.height + RecordingFit.above + RecordingFit.spacing
                    XCTAssertLessThanOrEqual(down, size.height + 1, what)
                }
            }
        }
    }

    func testTheThreeForms() {
        XCTAssertEqual(RecordingFit.fit(count: 6, in: CGSize(width: 1850, height: 890)).form, .side)
        XCTAssertEqual(RecordingFit.fit(count: 6, in: CGSize(width: 1400, height: 890)).form, .row)
        XCTAssertEqual(RecordingFit.fit(count: 6, in: CGSize(width: 688, height: 890)).form, .tall)
        let low = RecordingFit.fit(count: 6, in: CGSize(width: 308, height: 300))
        XCTAssertTrue(low.scrolls)
        XCTAssertEqual(low.picture.width, 308, "it scrolls; the picture is not shrunk")
    }

    // MARK: The layouts offered

    func testOnlyLayoutsThatWouldChangeThePictureAreOffered() {
        typealias R = RoomRecordingViewRules
        let table: [(others: Int, screen: Bool, chosen: RoomRecordingMode?, cards: [String], choice: Bool)] = [
            // Alone, the switch is still there: the room keeps the choice.
            (0, false, nil, [], true),
            (0, true, nil, ["Auto", "Screen only", "Just me"], true),
            (1, false, nil, ["Auto", "Active speaker", "Just me"], true),
            (1, true, nil, ["Auto", "Active speaker", "Screen + speaker", "Side by side", "Screen only", "Just me"], true),
            (2, false, nil, ["Auto", "Active speaker", "Side by side", "Gallery", "Just me"], true),
            (2, true, nil, ["Auto", "Active speaker", "Screen + speaker", "Side by side", "Gallery", "Screen only",
                            "Just me"], true),
            (0, false, .auto, ["Auto"], true),
            (0, false, .everyone, ["Gallery"], true),
            (0, false, .justMe, ["Just me"], true),
            (1, false, .sideBySide, ["Auto", "Active speaker", "Side by side", "Just me"], true),
        ]
        for row in table {
            let offer = R.offer(.init(others: row.others, screen: row.screen), chosen: row.chosen)
            let what = "\(row.others) \(row.screen) \(String(describing: row.chosen))"
            XCTAssertEqual(offer.cards.map(\.title), row.cards, what)
            XCTAssertEqual(offer.choice, row.choice, what)
        }
    }

    // MARK: People

    func testTilesKeepTheirShapeAndTheLastRowIsCentred() {
        for size in [CGSize(width: 1400, height: 180), CGSize(width: 1100, height: 950), CGSize(width: 320, height: 900)] {
            for count in [1, 2, 4, 5, 9, 25] {
                let laid = L.tiles(count, in: size)
                XCTAssertEqual(laid.places.count, count)
                let area = CGRect(x: 0, y: 0, width: size.width, height: laid.height).insetBy(dx: -0.5, dy: -0.5)
                for (i, tile) in laid.places.enumerated() {
                    XCTAssertTrue(area.contains(tile), "\(count) \(size) \(tile)")
                    XCTAssertGreaterThanOrEqual(tile.width / tile.height, 4.0 / 3 - 0.01)
                    XCTAssertLessThanOrEqual(tile.width / tile.height, 16.0 / 9 + 0.01)
                    XCTAssertFalse(laid.places.dropFirst(i + 1).contains { $0.intersects(tile) })
                }
                let last = laid.places.filter { $0.minY == laid.places.last!.minY }.reduce(CGRect.null) { $0.union($1) }
                XCTAssertEqual(last.midX, size.width / 2, accuracy: 1)
            }
        }
    }
}
