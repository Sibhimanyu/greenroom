import XCTest

/// The audience page: the code never covers the share, and the words fit their places.
final class RoomAudienceLayoutTests: XCTestCase {
    private let page = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    /// The page's own face.
    private func text() throws -> AudienceText {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Resources/mona-sans.woff2")
        CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        let found = (CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor])?.first
        let descriptor = try XCTUnwrap(found)
        return AudienceText { size, weight in
            let varied = CTFontDescriptorCreateCopyWithAttributes(
                descriptor, [kCTFontVariationAttribute: [0x77676874: weight]] as CFDictionary)
            return CTFontCreateWithFontDescriptor(varied, size, nil) as NSFont
        }
    }

    private let displays: [CGSize] = [
        CGSize(width: 1920, height: 1080), CGSize(width: 2560, height: 1600), CGSize(width: 2560, height: 1080),
        CGSize(width: 5120, height: 1440), CGSize(width: 1024, height: 768), CGSize(width: 1080, height: 1920),
    ]

    func testThePageHasTheDisplaysShape() {
        XCTAssertEqual(AudienceScreenLayout.page(for: CGSize(width: 1280, height: 720)), page.size)
        for display in displays {
            let made = AudienceScreenLayout.page(for: display)
            XCTAssertEqual(made.width / made.height, display.width / display.height, accuracy: 0.002)
            XCTAssertEqual(min(made.width, made.height), 1080)
        }
    }

    /// Every display, share, pair of switches, with and without a code.
    func testNothingOverlapsAndTheShareGivesUpNoMoreThanItMust() {
        for display in displays {
            let size = AudienceScreenLayout.page(for: display)
            let page = CGRect(origin: .zero, size: size)
            let area = page.insetBy(dx: AudienceScreenLayout.margin, dy: AudienceScreenLayout.margin)
            for aspect in [16.0 / 10, 16.0 / 9, 4.0 / 3, 9.0 / 32, 32.0 / 9] as [CGFloat] {
                for (questions, chat, code) in [(false, false, false), (false, false, true), (true, false, false),
                                                (false, true, true), (true, true, false), (true, true, true)] {
                    let p = AudienceScreenLayout.places(page: size, questions: questions, chat: chat, code: code, aspect: aspect)
                    let what = "\(display) aspect \(aspect) q \(questions) c \(chat) code \(code): \(p)"
                    XCTAssertEqual(p.screen.width / p.screen.height, aspect, accuracy: 0.001, what)
                    XCTAssertEqual(p.questions != nil, questions, what)
                    XCTAssertEqual(p.chat != nil, chat, what)
                    XCTAssertEqual(p.code != nil, code, what)
                    let all = [p.screen, p.questions, p.chat, p.code].compactMap { $0 }
                    for (i, a) in all.enumerated() {
                        XCTAssertTrue(area.insetBy(dx: -0.5, dy: -0.5).contains(a), what)
                        for b in all.dropFirst(i + 1) { XCTAssertFalse(a.insetBy(dx: 0.5, dy: 0.5).intersects(b), what) }
                    }
                    if questions || chat {
                        let narrowest = min(area.width - AudienceScreenLayout.side - AudienceScreenLayout.gap, area.height * aspect)
                        XCTAssertGreaterThanOrEqual(p.screen.width, narrowest - 0.5, what)
                    }
                }
            }
        }
    }

    func testWhereChatGoes() {
        func places(_ w: CGFloat, _ h: CGFloat, _ aspect: CGFloat) -> AudienceScreenLayout.Places {
            AudienceScreenLayout.places(page: AudienceScreenLayout.page(for: CGSize(width: w, height: h)),
                                        questions: true, chat: true, code: false, aspect: aspect)
        }
        // Wider display: the share keeps its full height, both stacked beside it.
        let wide = places(2560, 1080, 16.0 / 10)
        XCTAssertEqual(wide.screen.height, 1000, accuracy: 0.5)
        XCTAssertEqual(wide.questions?.minX, wide.chat?.minX)
        XCTAssertLessThan(wide.questions!.minY, wide.chat!.minY)
        // Very wide: side by side.
        XCTAssertEqual(places(5120, 1440, 16.0 / 10).questions?.minY, places(5120, 1440, 16.0 / 10).chat?.minY)
        // Room underneath: a strip, and the share does not shrink.
        let tall = places(1080, 1920, 16.0 / 9)
        XCTAssertEqual(tall.screen.width, 1000, accuracy: 0.5)
        XCTAssertGreaterThan(tall.chat!.minY, tall.screen.maxY)
        XCTAssertEqual(tall.questions?.minY, tall.chat?.minY)
        // Neither: it shrinks by the narrowest column and no more.
        XCTAssertEqual(places(1920, 1080, 16.0 / 9).screen.width, 1840 - 432 - 32, accuracy: 0.5)
    }

    /// Beside a column, the picture is in the middle of the height and the column keeps all of it.
    func testThePictureIsCentredBesideAFullHeightColumn() {
        let page = AudienceScreenLayout.page(for: CGSize(width: 1920, height: 1200))
        for code in [false, true] {
            let places = AudienceScreenLayout.places(page: page, questions: true, chat: true, code: code, aspect: 16.0 / 9)
            let bottom = places.code.map { $0.minX < places.questions!.minX ? $0.maxY : places.screen.maxY } ?? places.screen.maxY
            XCTAssertEqual((places.screen.minY + bottom) / 2, page.height / 2, accuracy: 1, "code \(code)")
            XCTAssertEqual(places.questions!.minY, AudienceScreenLayout.margin, accuracy: 0.5)
            XCTAssertEqual(places.chat!.maxY, page.height - AudienceScreenLayout.margin, accuracy: 0.5)
        }
    }

    /// Every set of things x displays x people x share shapes: nothing overlaps or leaves the page, words have
    /// room, faces keep their shape, and the share stays large on a wide display.
    func testEverySetOfThingsHasItsPlaces() {
        let parts = RoomAudiencePart.allCases
        for display in [CGSize(width: 1920, height: 1080), CGSize(width: 1920, height: 1200),
                        CGSize(width: 1024, height: 768), CGSize(width: 1080, height: 1920)] {
            let size = AudienceScreenLayout.page(for: display)
            let area = CGRect(origin: .zero, size: size).insetBy(dx: -0.5, dy: -0.5)
            for mask in 0..<(1 << parts.count) {
                let set = Set(parts.indices.filter { mask & (1 << $0) != 0 }.map { parts[$0] })
                if set.contains(.recording), !set.isDisjoint(with: [.room, .sharedScreen, .people]) { continue }
                if set.contains(.picture), !set.isDisjoint(with: [.room, .recording]) { continue }
                if set.isSuperset(of: [.room, .sharedScreen]) || set.isSuperset(of: [.room, .people]) { continue }
                for people in [1, 2, 5, 25] {
                    for aspect in [4.0 / 3, 16.0 / 9, 21.0 / 9] as [CGFloat] {
                        let p = AudienceScreenLayout.arrange(page: size, parts: set, people: people, aspect: aspect)
                        let what = "\(display) \(set.map(\.rawValue).sorted()) people \(people) aspect \(aspect): \(p)"
                        let all = [p.screen, p.questions, p.chat, p.code].compactMap { $0 } + p.people
                        for (i, a) in all.enumerated() {
                            XCTAssertTrue(area.contains(a), what)
                            XCTAssertGreaterThan(min(a.width, a.height), 100, what)
                            for b in all.dropFirst(i + 1) { XCTAssertFalse(a.insetBy(dx: 0.5, dy: 0.5).intersects(b), what) }
                        }
                        for face in p.people {
                            XCTAssertTrue((1.33...1.78).contains((face.width / face.height * 100).rounded() / 100), what)
                        }
                        for words in [p.questions, p.chat].compactMap({ $0 }) {
                            XCTAssertGreaterThanOrEqual(words.height, AudienceScreenLayout.lowest - 0.5, what)
                        }
                        let picture = !set.isDisjoint(with: [.room, .sharedScreen, .recording, .picture])
                        XCTAssertEqual(p.screen != nil, picture, what)
                        guard p.page == nil else {
                            XCTAssertEqual(set.count, 1, what)
                            continue
                        }
                        XCTAssertEqual(p.questions != nil, set.contains(.questions), what)
                        XCTAssertEqual(p.chat != nil, set.contains(.chat), what)
                        XCTAssertEqual(p.code != nil, set.contains(.code) && set != [.code], what)
                        if !picture, set.contains(.people) { XCTAssertEqual(p.people.count, people, what) }
                        if picture, set.contains(.people) {
                            let most = min(people, AudienceScreenLayout.faces(set))
                            XCTAssertTrue(p.people.count == most || (p.people.isEmpty && set.isSuperset(of: [.chat, .questions])), what)
                        }
                        // Wide pages: the share keeps at least 60% of the width, or all the height allows.
                        if let screen = p.screen, size.width > size.height, set.contains(.sharedScreen) {
                            let most = min(size.width * 0.6, (size.height - 80) * aspect * 0.75)
                            XCTAssertGreaterThanOrEqual(screen.width, most - 0.5, what)
                        }
                    }
                }
            }
        }
    }

    func testChatRowsFitHoweverManyThereAre() throws {
        let words = try text()
        let boxes = [CGSize(width: 1920, height: 1080), CGSize(width: 1920, height: 1200),
                     CGSize(width: 1024, height: 768), CGSize(width: 1080, height: 1920)].flatMap { display in
            [words.chat(words.full(AudienceScreenLayout.page(for: display)), full: true),
             words.chat(words.panel(CGRect(x: 0, y: 0, width: 432, height: AudienceScreenLayout.lowest)), full: false),
             words.chat(words.panel(CGRect(x: 0, y: 0, width: 432, height: 1000)), full: false)]
        }
        for box in boxes {
            for count in [1, 4, 30] {
                for line in ["Yes please", long] {
                    let lines = (1...count).map { RoomChatLine(id: "\($0)", name: "Maya", text: line) }
                    let shown = words.newest(lines, in: box)
                    XCTAssertEqual(shown, Array(lines.suffix(shown.count)))
                    XCTAssertFalse(shown.isEmpty)
                    let most = words.most(AudienceText.chatLines, in: box)
                    XCTAssertLessThanOrEqual(words.height(shown.map(\.text), in: box, lines: most), box.height,
                                             "\(count) of \(line.count) letters in \(box)")
                }
            }
        }
    }

    private let long = String(repeating: "Could you go back to the earlier slide and say that once more? ", count: 6)
    private var samples: [[String]] {
        [["Yes"], ["Why does the reading drift?", "Yes"], [long], [long, long, long, long, long, long],
         Array(repeating: "Message number 29", count: 30), [String(repeating: "a", count: 600)],
         ["one\ntwo\nthree\nfour\nfive\nsix", "பேசுவது கேட்கிறதா?"]]
    }

    func testTheWordsStayInTheirPlaces() throws {
        let words = try text()
        // The lowest strip there can be.
        let strip = CGRect(x: 0, y: 0, width: 660, height: AudienceScreenLayout.strip)
        for box in [words.full(page.size), words.panel(CGRect(x: 0, y: 0, width: 432, height: 700)), words.panel(strip)] {
            XCTAssertGreaterThan(box.height, 130)
            for (sample, texts) in samples.enumerated() {
                for cap in [AudienceText.questionLines, AudienceText.chatLines] {
                    let most = words.most(cap, in: box)
                    let shown = Array(texts.prefix(words.fitting(texts, in: box, lines: most)))
                    let big = words.grown(shown, in: box, lines: most)
                    let what = "sample \(sample), \(most) lines, box \(box.width)x\(box.height)"
                    XCTAssertGreaterThanOrEqual(big.size, box.size, what)
                    XCTAssertLessThanOrEqual(big.size, box.size * AudienceText.growth + 1, what)
                    XCTAssertLessThanOrEqual(words.height(shown, in: big, lines: most), box.height, what)
                    for text in shown {
                        let cut = words.cut(text, in: big, lines: most)
                        XCTAssertLessThanOrEqual(words.lines(cut, big), most, what)
                        if cut != text, text.contains(" ") {
                            let kept = String(cut.dropLast())
                            XCTAssertTrue(text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                                .hasPrefix(kept + " "), "cut in the middle of a word: " + what)
                        }
                    }
                }
            }
        }
    }

    func testFewWordsAreLargerAndManyAreNot() throws {
        let words = try text()
        XCTAssertGreaterThan(words.grown(["Yes"], in: words.full(page.size), lines: 4).size, words.full(page.size).size)
        let box = words.full(page.size)
        let many = Array(repeating: long, count: 8)
        let shown = Array(many.prefix(words.fitting(many, in: box, lines: 4)))
        XCTAssertLessThan(words.grown(shown, in: box, lines: 4).size, box.size * AudienceText.growth)
    }

    func testNewestKeepsTheLatestInOrder() throws {
        let words = try text()
        let lines = (1...30).map { RoomChatLine(id: "\($0)", name: "Ravi", text: "Message \($0)") }
        let shown = words.newest(lines, in: words.panel(CGRect(x: 0, y: 0, width: 660, height: 420)))
        XCTAssertFalse(shown.isEmpty)
        XCTAssertEqual(shown, Array(lines.suffix(shown.count)))
    }

    /// A reply takes its quote\u{2019}s room too, so no message is cut in half.
    func testAQuoteTakesItsRoomInTheChat() {
        let words = AudienceText { NSFont.systemFont(ofSize: $0, weight: NSFont.Weight(($1 - 400) / 1000)) }
        let box = words.chat(words.panel(CGRect(x: 0, y: 0, width: 660, height: 700)), full: false)
        XCTAssertEqual(words.quoteHeight(nil, box), 0)
        let quote = "Priya: " + String(repeating: "a long question ", count: 20)
        XCTAssertGreaterThan(words.rowHeight("Yes", box, lines: 4, quote: quote), words.rowHeight("Yes", box, lines: 4))
        let lines = (0..<12).map { n in
            var line = RoomChatLine(id: "\(n)", name: "Priya", text: "Yes")
            line.quote = quote
            return line
        }
        let shown = words.newest(lines, in: box)
        XCTAssertLessThan(shown.count, words.newest(lines.map { var l = $0; l.quote = nil; return l }, in: box).count)
        XCTAssertLessThanOrEqual(words.height(shown.map(\.text), in: box, lines: words.most(4, in: box), quotes: shown.map(\.quote)),
                                 box.height)
    }
}
