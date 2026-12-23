import ImageIO
import XCTest

// Spec: studio-recording R149, the Chat box is the only chat: its two looks, its messages, pictures, files and links,
// and reactions that rise from anywhere.
final class ChatLookRulesTests: XCTestCase {
    private typealias R = OverlayRules

    private let chat = CGRect(x: 0, y: 0, width: 400, height: 500)
    private func msg(_ id: String, at t: TimeInterval) -> OverlayMessage {
        OverlayMessage(id: id, sender: "Ana", text: "hello \(id)", arrival: t)
    }
    private func part(_ fraction: CGFloat) -> CGRect { CGRect(x: 0, y: 0, width: 400, height: 500 * fraction) }

    // Spec: studio-recording R149.2
    func testTheLookIsSeeThroughFromFifteenPercentCovered() {
        XCTAssertFalse(ChatLookRules.seeThrough(chat: chat, under: []))
        XCTAssertFalse(ChatLookRules.seeThrough(chat: chat, under: [part(0.14)]))
        XCTAssertTrue(ChatLookRules.seeThrough(chat: chat, under: [part(0.15)]))
        XCTAssertTrue(ChatLookRules.seeThrough(chat: chat, under: [CGRect(x: -500, y: -500, width: 2000, height: 2000)]))
        XCTAssertFalse(ChatLookRules.seeThrough(chat: chat, under: [CGRect(x: 400, y: 0, width: 800, height: 500)]), "beside it")
    }

    // Spec: studio-recording R149.2 (their union, not their sum)
    func testOverlappingBoxesAreCountedOnce() {
        XCTAssertFalse(ChatLookRules.seeThrough(chat: chat, under: [part(0.1), part(0.1)]), "the same tenth twice is a tenth")
        XCTAssertEqual(ChatLookRules.coveredArea(of: chat, by: [part(0.1), part(0.1)]), 20_000)
        let two = [CGRect(x: 0, y: 0, width: 200, height: 100), CGRect(x: 100, y: 50, width: 200, height: 100)]
        XCTAssertEqual(ChatLookRules.coveredArea(of: chat, by: two), 20_000 + 20_000 - 5_000)
        XCTAssertTrue(ChatLookRules.seeThrough(chat: chat, under: two))
    }

    // Spec: studio-recording R149.2 (the boxes drawing now, not every box of the design)
    func testOnlyBoxesDrawingNowCount() {
        let design = ShotDesign(id: "custom-r149", name: "R", boxes: [
            ShotBox(id: "s", role: .share, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
            ShotBox(id: "c", role: .myCamera, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 1)),
            ShotBox(id: "chat", role: .chat, rect: UnitRect(x: 0.7, y: 0, w: 0.3, h: 1))])
        let shared = ShotDesignRules.overlayRegions(.design(design), DirectorSources(ownerCameraOn: true, shareOn: true, chatOn: true))
        XCTAssertTrue(shared.chatSeeThrough)
        let none = ShotDesignRules.overlayRegions(.design(design), DirectorSources(ownerCameraOn: true, chatOn: true))
        XCTAssertFalse(none.chatSeeThrough, "nobody shares: only the camera, which is beside the chat")
    }

    // Spec: studio-recording R149.3
    func testRowsAreAsManyAsFitTheHeightAndNeverFadeWithTime() {
        let many = (0..<20).map { msg("m\($0)", at: Double($0)) }
        func layout(_ area: CGFloat) -> ChatStreamRules.Layout {
            ChatStreamRules.place(messages: many, now: 10_000, ticker: false, area: area, gap: 16) { _ in 100 }
        }
        XCTAssertEqual(layout(340).rows.map(\.index), [19, 18, 17], "newest first, at the foot")
        XCTAssertEqual(layout(340).rows.map(\.bottom), [0, 116, 232])
        XCTAssertEqual(layout(1000).rows.count, 9, "no fixed limit")
        XCTAssertTrue(layout(1000).rows.allSatisfy { $0.opacity == 1 }, "nothing fades with time")
    }

    // Spec: studio-recording R149.3 (only what crosses the top edge fades)
    func testOnlyWhatCrossesTheTopFades() {
        let few = [msg("a", at: 0), msg("b", at: 1)]
        let fits = ChatStreamRules.place(messages: few, now: 100, ticker: false, area: 300, gap: 16) { _ in 100 }
        XCTAssertEqual(fits.strength, 0)
        let over = ChatStreamRules.place(messages: few, now: 100, ticker: false, area: 200, gap: 16) { _ in 100 }
        XCTAssertEqual(over.strength, 1, accuracy: 0.001)
        XCTAssertEqual(over.zone, ChatStreamRules.fadeZone)
        let tight = ChatStreamRules.place(messages: few, now: 100, ticker: false, area: 120, gap: 16) { _ in 100 }
        XCTAssertEqual(tight.zone, 20, "never over the newest message")
    }

    // Spec: studio-recording R149.3
    func testANewMessageSlidesInAndPushesTheOthersUp() {
        let m = [msg("a", at: 0), msg("b", at: 10)]
        let mid = ChatStreamRules.place(messages: m, now: 10 + R.rowSlide / 2, ticker: false, area: 600, gap: 16) { _ in 100 }
        XCTAssertLessThan(mid.rows[0].bottom, 0)
        XCTAssertTrue(mid.rows[1].bottom > 0 && mid.rows[1].bottom < 116)
    }

    // Spec: studio-recording R149.4
    func testASmallBoxIsATicker() {
        XCTAssertTrue(ChatLookRules.isTicker(boxHeight: 319))
        XCTAssertFalse(ChatLookRules.isTicker(boxHeight: 320))
        let regions = OverlayRegions(chat: CGRect(x: 0, y: 0, width: 600, height: 300), chatSeeThrough: true)
        XCTAssertTrue(OverlaySettings().effective(regions: regions).chatTicker)
        let m = [msg("a", at: 0)]
        let gone = ChatStreamRules.place(messages: m, now: R.commentHold + R.rowFade, ticker: true, area: 280, gap: 16) { _ in 100 }
        XCTAssertTrue(gone.rows.isEmpty)
        let fading = ChatStreamRules.place(messages: m, now: R.commentHold + R.rowFade / 2, ticker: true, area: 280, gap: 16) { _ in 100 }
        XCTAssertEqual(fading.rows.first?.opacity ?? 0, 0.5, accuracy: 0.001)
        let f = OverlayFrame(settings: OverlaySettings(), messages: m, now: 600)
        XCTAssertFalse(R.hasContent(f.effective(regions: regions)))
        var solid = regions; solid.chatSeeThrough = false
        XCTAssertFalse(OverlaySettings().effective(regions: solid).chatTicker, "a small solid box keeps its messages")
    }

    // Spec: studio-recording R149.7
    func testLinksAreShortenedBeforeTheCut() {
        XCTAssertEqual(R.admit(content: "see https://www.example.com/page?utm=1&b=2 now", isPrivate: false), "see example.com/page now")
        XCTAssertEqual(R.admitted(content: "http://example.com/", isPrivate: false)?.links, ["example.com"])
        let long = R.shortLink("https://example.com/" + String(repeating: "a", count: 60))
        XCTAssertEqual(long.count, 40)
        XCTAssertTrue(long.hasSuffix("\u{2026}"))
        let words = String(repeating: "w ", count: 58) + "https://www.example.com/path?" + String(repeating: "q", count: 200)
        XCTAssertTrue(R.admit(content: words, isPrivate: false)!.hasSuffix("example.com/path"), "cut after shortening")
        XCTAssertEqual(R.admit(content: "write to ana@example.com", isPrivate: false), "write to ana@example.com")
    }

    // Spec: studio-recording R149.7
    func testTheUnderlineFindsTheLinkAlsoWhenTheCutWentThroughIt() {
        let text = "go to example.com/a now"
        XCTAssertEqual(R.linkRanges(in: text, links: ["example.com/a"]).map { String(text[$0]) }, ["example.com/a"])
        let cut = "go to example.com/a-long\u{2026}"
        XCTAssertEqual(R.linkRanges(in: cut, links: ["example.com/a-long-path"]).map { String(cut[$0]) }, ["example.com/a-long\u{2026}"])
    }

    // Spec: studio-recording R149.6
    func testAFileNameIsCutInTheMiddleSoTheEndingShows() {
        XCTAssertEqual(R.cutMiddle("short.pdf") { $0.count <= 20 }, "short.pdf")
        let cut = R.cutMiddle("Quarterly planning notes for everyone.pdf") { $0.count <= 20 }
        XCTAssertEqual(cut.count, 20)
        XCTAssertTrue(cut.hasSuffix(".pdf"))
        XCTAssertTrue(cut.hasPrefix("Quart"))
        XCTAssertTrue(cut.contains("\u{2026}"))
    }

    // Spec: studio-recording R149.6 (a stranger's name is words, never a path)
    func testAReceivedNameIsShownWithoutFoldersOrDirectionMarks() {
        XCTAssertEqual(R.fileName("../../etc/passwd"), "passwd")
        XCTAssertEqual(R.fileName("a\u{202E}fdp.exe\n"), "afdp.exe")
        XCTAssertEqual(R.fileName("  "), "File")
        let name = R.pictureFileName(id: "../../x", png: false)
        XCTAssertTrue(R.isPictureFileName(name))
        for bad in ["../x.jpg", "a.jpg", "0123456789abcdef.gif", "0123456789abcdef.jpg/..", "Take.mp4"] {
            XCTAssertFalse(R.isPictureFileName(bad), bad)
        }
    }

    // Spec: studio-recording R149.5
    func testAPictureIsWholeNeverEnlargedAndWithinItsLimits() {
        let wide = CGSize(width: 1280, height: 720)
        XCTAssertEqual(R.pictureSize(pixels: wide, maxWidth: 600, boxHeight: 1000, seeThrough: false), CGSize(width: 462, height: 260))
        XCTAssertEqual(R.pictureSize(pixels: wide, maxWidth: 600, boxHeight: 1000, seeThrough: true), CGSize(width: 320, height: 180))
        XCTAssertEqual(R.pictureSize(pixels: wide, maxWidth: 200, boxHeight: 1000, seeThrough: false).width, 200)
        XCTAssertEqual(R.pictureSize(pixels: wide, maxWidth: 600, boxHeight: 200, seeThrough: false).height, 120, "60% of the box")
        XCTAssertEqual(R.pictureSize(pixels: CGSize(width: 40, height: 30), maxWidth: 600, boxHeight: 1000, seeThrough: false), CGSize(width: 40, height: 30))
    }

    // Spec: studio-recording R149.8 R21.2
    func testPrivateMessagesAndFilesAreNeverAdmitted() {
        XCTAssertNil(R.admitted(content: "https://example.com", isPrivate: true))
        for outgoing in [false, true] {
            for finished in [false, true] {
                XCTAssertFalse(ChatIntakeRules.showsFile(isPrivate: true, isOutgoing: outgoing, finished: finished))
            }
        }
        XCTAssertTrue(ChatIntakeRules.showsFile(isPrivate: false, isOutgoing: false, finished: false), "offered to everyone: a row")
        XCTAssertFalse(ChatIntakeRules.showsFile(isPrivate: false, isOutgoing: true, finished: false), "yours once it has gone")
        XCTAssertTrue(ChatIntakeRules.showsFile(isPrivate: false, isOutgoing: true, finished: true))
    }

    // MARK: Reactions

    private func rx(_ id: String, at t: TimeInterval) -> OverlayReaction { OverlayReaction(id: id, sender: "B", glyph: "x", arrival: t) }

    // Spec: studio-recording R149.9
    func testAReactionsPlaceComesFromItsIdAndItStaysInsideTheMargin() {
        typealias Q = RisingReactionRules
        let reactions = (0..<200).map { rx("id-\($0)", at: Double($0) * 5) }
        var xs = Set<Int>(), ys = Set<Int>()
        for (i, r) in reactions.enumerated() {
            let first = Q.risers([r], now: r.arrival).first!
            XCTAssertEqual(Q.risers([r], now: r.arrival), Q.risers([r], now: r.arrival))
            xs.insert(Int(first.x / 200)); ys.insert(Int(first.y / 100))
            guard i < 20 else { continue }
            for t in stride(from: r.arrival, to: r.arrival + Q.life, by: 0.1) {
                let f = Q.risers([r], now: t).first!
                let half = OverlayRules.Metrics.reactionSize * CGFloat(f.scale) / 2
                XCTAssertGreaterThanOrEqual(f.x - half, Q.margin); XCTAssertLessThanOrEqual(f.x + half, 1920 - Q.margin)
                XCTAssertGreaterThanOrEqual(f.y - half, Q.margin); XCTAssertLessThanOrEqual(f.y + half, 1080 - Q.margin)
            }
        }
        XCTAssertGreaterThanOrEqual(xs.count, 8, "all over the width")
        XCTAssertGreaterThanOrEqual(ys.count, 5, "and the height")
        let one = rx("a", at: 0)
        let start = Q.risers([one], now: 0).first!, end = Q.risers([one], now: Q.life - 0.001).first!
        XCTAssertEqual(start.y - end.y, 270, accuracy: 1, "a quarter of the picture")
        XCTAssertTrue(Q.risers([one], now: Q.life + 0.01).isEmpty)
    }

    // Spec: studio-recording R149.9
    func testReactionsAreSpreadOutAndAtMostTwelve() {
        typealias Q = RisingReactionRules
        let burst = (0..<12).map { rx("b\($0)", at: 1) }
        let up = Q.risers(burst, now: 1)
        XCTAssertEqual(up.count, 12)
        for (i, a) in up.enumerated() {
            for b in up.dropFirst(i + 1) { XCTAssertGreaterThanOrEqual(hypot(a.x - b.x, a.y - b.y), Q.spacing, "\(a.id) \(b.id)") }
        }
        XCTAssertEqual(Q.risers((0..<40).map { rx("c\($0)", at: 1) }, now: 1.5).count, OverlayRules.maxReactions)
        // A later arrival never moves one already in the air.
        XCTAssertEqual(Q.risers([burst[0]], now: 1.5).first, Q.risers(burst, now: 1.5).first { $0.id == "b0" })
    }

    // MARK: Takes

    private func snapshot(_ roles: [(ShotRole, UnitRect)], settings: OverlaySettings = OverlaySettings()) -> ProgramLayoutSnapshot {
        let design = ShotDesign(id: "custom-r149", name: "R", boxes: roles.enumerated().map { ShotBox(id: "b\($0.offset)", role: $0.element.0, rect: $0.element.1) })
        let sources = DirectorSources(ownerCameraOn: true, chatOn: true, reactionsOn: true)
        return ProgramLayoutSnapshot.make(shot: .design(design), sources: sources, settings: settings, cameraShape: .rounded)
    }

    // Spec: studio-recording R149.2 R149.10
    func testTheLookIsKeptInTheTakeSoPlaybackDoesNotRecomputeIt() throws {
        let over = snapshot([(.myCamera, UnitRect(x: 0, y: 0, w: 1, h: 1)), (.chat, UnitRect(x: 0, y: 0, w: 0.4, h: 0.5))])
        XCTAssertEqual(over.chatLook, "seeThrough")
        XCTAssertEqual(over.reactionMotion, "anywhere")
        let back = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: JSONEncoder().encode(over))
        XCTAssertEqual(back.settings.chatLook, .seeThrough)
        XCTAssertFalse(back.settings.comments)
        XCTAssertTrue(back.settings.reactionsRise)
        var panel = over; panel.chatLook = "solid"
        XCTAssertEqual(panel.settings.chatLook, .solid, "what was written wins, whatever the boxes say")
        let none = snapshot([(.myCamera, UnitRect(x: 0, y: 0, w: 1, h: 1))])
        XCTAssertNil(none.settings.chatLook)
        XCTAssertFalse(none.settings.comments)
    }

    // Spec: studio-recording R149.10
    func testAnOldLayoutEntryDecodesAndDrawsAsBefore() throws {
        let old = #"{"shot":"R","cameraShape":"rounded","chatOn":true,"reactionsOn":true,"reactionsRegion":{"x":1344,"y":540,"width":576,"height":540},"boxes":[]}"#
        let s = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: Data(old.utf8))
        XCTAssertNil(s.chatLook); XCTAssertNil(s.reactionMotion)
        XCTAssertTrue(s.settings.comments, "the column of R44")
        XCTAssertFalse(s.settings.reactionsRise, "the right side of R52")
        XCTAssertEqual(s.regions.reactions, CGRect(x: 1344, y: 540, width: 576, height: 540))
        var panel = s; panel.chatPanel = true; panel.chatOn = false
        XCTAssertEqual(panel.settings.chatLook, .solid)
        let line = #"{"t":1,"chatShown":"a","sender":"S","text":"hi"}"#
        let e = try JSONDecoder().decode(ProgramLayoutEntry.self, from: Data(line.utf8))
        XCTAssertNil(e.file); XCTAssertNil(e.picture); XCTAssertNil(e.links)
    }

    private func png(width: Int, height: Int) throws -> URL {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.5, green: 0.4, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("r149-\(UUID().uuidString).png")
        let out = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // Spec: studio-recording R149.5 R149.8
    func testAPictureIsKeptSmallAndAnUnreadableFileGivesNone() throws {
        let picture = try XCTUnwrap(ChatPictures.make(from: png(width: 3000, height: 1500), id: "one"))
        XCTAssertEqual(picture.pixels, CGSize(width: 1280, height: 640))
        XCTAssertLessThanOrEqual(picture.image.height, ChatPictures.drawnHeight)
        XCTAssertTrue(R.isPictureFileName(picture.name))
        let junk = FileManager.default.temporaryDirectory.appendingPathComponent("r149-junk-\(UUID().uuidString).png")
        try Data("not a picture".utf8).write(to: junk)
        defer { try? FileManager.default.removeItem(at: junk) }
        XCTAssertNil(ChatPictures.make(from: junk, id: "two"))
    }

    // Spec: studio-recording R149.8
    func testAPictureIsKeptInTheTakeAndAMissingOneLeavesTheFileRow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("r149-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = folder.appendingPathComponent("Take.mp4")
        let picture = try XCTUnwrap(ChatPictures.make(from: png(width: 200, height: 100), id: "f"))
        let pictures = TakeFiles.chatFolder(for: take)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try picture.data.write(to: pictures.appendingPathComponent(picture.name))
        XCTAssertTrue(TakeFiles.owned(by: take).contains(pictures), "trashed with the take")
        XCTAssertTrue(TakeFiles.recordingLeftovers(of: take).contains(pictures))

        var shown = ProgramLayoutEntry.chat(OverlayMessage(id: "f", sender: "S", text: "", arrival: 0, file: "plan.png"))
        shown.t = 1
        XCTAssertEqual(shown.text, "plan.png", "an older build shows the name")
        var arrived = ProgramLayoutEntry(t: 4, picture: picture.name, pictureFor: "f")
        arrived.t = 4
        let layout = snapshot([(.chat, UnitRect(x: 0, y: 0, w: 0.4, h: 1))])
        let line = ProgramLayoutTimeline(entries: [ProgramLayoutEntry(t: 0, layout: layout), shown, arrived])
        XCTAssertEqual(line.pictureNames, [picture.name])
        let loaded = try XCTUnwrap(ChatPictures.load(pictures.appendingPathComponent(picture.name)))
        let store = [loaded.name: loaded]
        func message(_ t: Double, _ p: [String: OverlayPicture]) -> OverlayMessage? {
            OverlayPlaybackRules.Prepared(line).frame(at: t, edits: TimelineEdits(), pictures: p)?.frame.messages.first
        }
        XCTAssertNil(message(2, store)?.picture, "a file row until it arrived")
        XCTAssertEqual(message(2, store)?.file, "plan.png")
        XCTAssertEqual(message(5, store)?.picture, loaded)
        XCTAssertEqual(OverlayPlaybackRules.frame(at: 5, timeline: line, edits: TimelineEdits(), pictures: store)?.frame.messages.first?.picture, loaded)
        XCTAssertNil(message(5, [:])?.picture, "missing: the file row")
        XCTAssertEqual(message(5, [:])?.file, "plan.png")
    }

    // Spec: studio-recording R149.9 (the Reactions box is dropped on load, nothing else moves)
    func testASavedReactionsBoxIsDroppedOnLoad() throws {
        let boxes = [ShotBox(id: "c", role: .myCamera, rect: UnitRect(x: 0.1, y: 0.1, w: 0.5, h: 0.5)),
                     ShotBox(id: "r", role: .reactions, rect: UnitRect(x: 0.7, y: 0.5, w: 0.3, h: 0.5))]
        let saved = ShotDesign(id: "custom-x", name: "X", boxes: boxes)
        let loaded = try JSONDecoder().decode(ShotDesign.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(loaded.boxes, [boxes[0]])
        let only = ShotDesign(id: "custom-y", name: "Y", boxes: [boxes[1]])
        let library = ShotLibrary(saved: [only])
        XCTAssertEqual(library.design("custom-y")?.boxes, [])
        let drawn = ShotDesignRules.resolve(library.design("custom-y")!, DirectorSources())
        XCTAssertTrue(drawn.fellBackToStage, "a scene left with no box is still a scene")
        XCTAssertFalse(ShotRole.editable.contains(.reactions))
        XCTAssertFalse(ShotBuiltIns.all.contains { $0.boxes.contains { $0.role == .reactions } })
    }

    // Spec: studio-recording R149.8 (the pictures go with the chat, and only with it)
    func testSharingWithoutChatLeavesThePicturesOut() {
        var options = ShareOptions()
        let path = "Take chat/0123456789abcdef.jpg"
        XCTAssertEqual(ShareIncludeRules.decide(path, options: options), .include)
        options.includeChat = false
        XCTAssertEqual(ShareIncludeRules.decide(path, options: options), .skip("chat"))
        XCTAssertEqual(ShareIncludeRules.decide("Take.mp4", options: options), .include)
    }
}
