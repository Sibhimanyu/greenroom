import AVFoundation
import CoreImage
import XCTest

/// My view never changes because of the recording (plans/rooms/briefs/day-8-my-view-stays.md).
/// With `TEST_RUNNER_ROOM_DAY8_OUT` set to a file, `testPicturesAndTime` writes the two pictures there and times them.
final class RoomViewsTests: XCTestCase {
    private let me = SpeakerDwell.owner

    private func sources(_ people: Int, screen: Bool) -> DirectorSources {
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = true
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        facts.directGuests = (1..<max(people, 1)).map {
            RoomMember(id: UInt32($0), name: "Guest \($0)", videoOn: true, isMyself: false)
        }
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = people > 1
        var seats = EveryoneSeats()
        var made = ProgramFreshnessRules.sources(room: room, live: .init(ownerScreenOn: screen), seats: &seats)
        made.faces[me] = nil   // your camera is on
        return made
    }

    /// Two rooms side by side: one whose recording is left alone, one that is told otherwise part way.
    private struct Run {
        var views = RoomViews()
        let sources: DirectorSources
        let people: Int
        let screen: Bool

        mutating func step(_ now: TimeInterval, separate: Bool, mode: RoomRecordingMode, includeMe: Bool = false)
            -> (mine: RoomViews.Picture, recording: RoomViews.Picture) {
            var inputs = RoomAuto.Inputs()
            inputs.others = people > 1 ? (1..<people).map(UInt32.init) : []
            // Somebody else talks every few seconds, so there are moves to get wrong.
            if people > 1 { inputs.sounding = [UInt32(1 + Int(now / 7) % (people - 1))] }
            inputs.screen = screen
            inputs.sharer = screen ? SpeakerDwell.owner : nil
            inputs.mode = mode
            inputs.alwaysIncludeMe = includeMe
            let empty = ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false)
            return views.step(inputs, separate: separate, now: now) { RoomStageLook.place($0, sources, over: empty) }
        }
    }

    func testMyViewIsTheSameBeforeDuringAndAfterASeparateRecording() {
        for people in [1, 2, 5, 40] {
            for screen in [false, true] {
                let picks: [RoomRecordingMode] = [.auto, .activeSpeaker, .sideBySide, .everyone, .justMe, .person(1), .screenOnly,
                                                  .screenAndSpeaker]
                for pick in picks {
                    var left = Run(sources: sources(people, screen: screen), people: people, screen: screen)
                    var changed = left
                    for tick in 0...600 {
                        let now = Double(tick) / 20
                        let separate = (8..<20).contains(now)
                        let a = left.step(now, separate: false, mode: .auto)
                        let b = changed.step(now, separate: separate, mode: pick, includeMe: true)
                        let where_ = "\(people) \(screen) \(pick) \(now)"
                        XCTAssertEqual(b.mine.shot, a.mine.shot, where_)
                        XCTAssertEqual(a.recording.shot, a.mine.shot, "one picture while they are the same: \(where_)")
                        // Long after it went back to the same, one picture again.
                        if now > 25 || now < 8 { XCTAssertEqual(b.recording.shot, b.mine.shot, where_) }
                        if b.mine.shot != a.mine.shot { return }
                    }
                }
            }
        }
    }

    /// Day 22: in the count down the room window moves into the recording's layout and back; nothing else moves.
    func testTheCountDownMovesOnlyTheWindowAndBack() {
        var views = RoomViews(), plain = RoomViews()
        let made = sources(5, screen: false)
        var inputs = RoomAuto.Inputs()
        inputs.others = [1, 2, 3, 4]
        inputs.mode = .justMe
        let empty = ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false)
        func place(_ picture: RoomShowing) -> ResolvedShot { RoomStageLook.place(picture, made, over: empty) }
        var moved = false
        for tick in 0...200 {
            let now = Double(tick) / 20, peek = (2..<5).contains(now)
            let a = plain.step(inputs, separate: true, now: now, place: place)
            let b = views.step(inputs, separate: true, peek: peek, now: now, place: place)
            XCTAssertEqual(b.mine.shot, a.mine.shot, "\(now)")
            XCTAssertEqual(b.recording.shot, a.recording.shot, "\(now)")
            if now < 2 { XCTAssertNil(views.window, "\(now)") }
            if peek {
                let window = views.window!.shot
                if window != b.mine.shot, window != b.recording.shot { moved = true }
                if now > 3 { XCTAssertEqual(window, b.recording.shot, "\(now)") }
            }
            if now > 6 { XCTAssertNil(views.window, "back to my view: \(now)") }
        }
        XCTAssertTrue(moved, "it glides, it does not jump")
    }

    func testTheCountDownShowsNothingElseWhileTheyAreTheSame() {
        var views = RoomViews()
        let made = sources(3, screen: false)
        var inputs = RoomAuto.Inputs()
        inputs.others = [1, 2]
        let empty = ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false)
        _ = views.step(inputs, separate: false, peek: true, now: 0) { RoomStageLook.place($0, made, over: empty) }
        XCTAssertNil(views.window)
    }

    func testAPickChangesOnlyTheRecordingAndGoingBackGlides() {
        var run = Run(sources: sources(5, screen: false), people: 5, screen: false)
        for tick in 0..<40 { _ = run.step(Double(tick) / 20, separate: false, mode: .justMe) }
        var both = run.step(2, separate: false, mode: .justMe)
        XCTAssertEqual(both.recording.shot, both.mine.shot, "a pick does nothing while it is the same as your view")
        for tick in 41...100 { both = run.step(Double(tick) / 20, separate: true, mode: .justMe) }
        XCTAssertEqual(both.recording.result.picture, RoomShowing(kind: .full, main: [me]))
        XCTAssertNotEqual(both.mine.result.picture, both.recording.result.picture)
        let held = both.recording.shot
        // Back to the same: the recording starts from where it was, my view stays, and they meet.
        let back = run.step(5.05, separate: false, mode: .justMe)
        XCTAssertEqual(back.mine.shot, both.mine.shot)
        XCTAssertNotEqual(back.recording.shot, back.mine.shot)
        XCTAssertEqual(back.recording.shot.boxes.first { $0.sources == [.ownerCamera] }?.rect.width ?? 0,
                       held.boxes.first?.rect.width ?? -1, accuracy: 40, "no jump")
        var last = back
        for tick in 102...130 { last = run.step(Double(tick) / 20, separate: false, mode: .justMe) }
        XCTAssertEqual(last.recording.shot, last.mine.shot)
    }

    // MARK: Pictures

    func testPicturesAndTime() throws {
        guard let out = ProcessInfo.processInfo.environment["ROOM_DAY8_OUT"] else { return }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CIContext(options: [.workingColorSpace: srgb, .cacheIntermediates: false])
        func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
            CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: srgb)!).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720))
        }
        /// A head and shoulders on a wall: nobody's face.
        func camera(_ n: Int) -> CIImage {
            let walls: [(CGFloat, CGFloat, CGFloat)] = [(0.55, 0.42, 0.30), (0.30, 0.42, 0.46), (0.42, 0.36, 0.48)]
            func disc(_ y: CGFloat, _ radius: CGFloat, _ fill: CIColor) -> CIImage {
                CIFilter(name: "CIRadialGradient", parameters: [
                    "inputCenter": CIVector(x: 640, y: y), "inputRadius0": radius - 2, "inputRadius1": radius + 2,
                    "inputColor0": fill, "inputColor1": CIColor.clear])!.outputImage!
            }
            let wall = walls[n % walls.count]
            return disc(430, 130, CIColor(red: 0.86, green: 0.68, blue: 0.54))
                .composited(over: disc(-40, 320, CIColor(red: 0.16, green: 0.22, blue: 0.2)))
                .composited(over: colour(wall.0, wall.1, wall.2)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720))
        }
        let drawing = ShotDrawing()
        func inputs(_ people: Int) -> ShotDrawing.Inputs {
            var made = ShotDrawing.Inputs(sources: sources(people, screen: false))
            made.ownerName = "You"
            let scene = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0,
                                   bottomInset: 0, cutoutHeightFraction: 0, cutoutRightInset: 0), showsContent: false,
                                   showsCamera: false, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                                   background: "Normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil,
                                   cameraRect: nil, plateRect: nil, screenSourceSize: nil, cameraSourceSize: nil,
                                   cameraSourceRect: nil, whiteboardMode: false, marksPresent: false, alpha: "none")
            var layers = StageLayerFrame(time: .zero, screen: nil, screenSeq: 0, marks: nil, camera: nil, cameraPTS: nil,
                                         mask: nil, scene: scene)
            layers.picture = .plain(camera(0))
            made.layers = layers
            for id in 1..<max(people, 1) {
                made.pictures[.person(UInt32(id))] = camera(id)
                made.names[UInt32(id)] = "Guest \(id)"
            }
            return made
        }
        var sheet = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1940, height: 1100))
        for (row, people) in [1, 4].enumerated() {
            var run = Run(sources: sources(people, screen: false), people: people, screen: false)
            var both = run.step(0, separate: false, mode: .auto)
            for tick in 1...80 { both = run.step(Double(tick) / 20, separate: true, mode: .justMe) }
            for (column, shot) in [both.mine.shot, both.recording.shot].enumerated() {
                let picture = drawing.picture(of: shot, inputs(people)).transformed(by: .init(scaleX: 0.5, y: 0.5))
                sheet = picture.transformed(by: .init(translationX: CGFloat(column) * 980, y: CGFloat(1 - row) * 560))
                    .composited(over: sheet)
            }
        }
        try context.writePNGRepresentation(of: sheet, to: URL(fileURLWithPath: out), format: .RGBA8, colorSpace: srgb)

        // Both pictures of nine, one after the other, as a tick draws them.
        var run = Run(sources: sources(9, screen: false), people: 9, screen: false)
        let drawn = inputs(9)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]] as CFDictionary, &buffer)
        var times: [Double] = []
        for tick in 0..<90 {
            let began = CFAbsoluteTimeGetCurrent()
            let both = run.step(Double(tick) / 20, separate: true, mode: .activeSpeaker)
            for shot in [both.mine.shot, both.recording.shot] {
                context.render(drawing.picture(of: shot, drawn), to: buffer!, bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                               colorSpace: srgb)
            }
            times.append((CFAbsoluteTimeGetCurrent() - began) * 1000)
        }
        times.sort()
        print("day8 both pictures ms: median \(times[times.count / 2]) p95 \(times[times.count * 95 / 100]) max \(times.last!)")
        XCTAssertLessThan(times[times.count / 2], 15)
    }

    /// Day 18: what the second composition costs a frame, drawn and rendered as the program does, with the recording
    /// on "Just me" so that my view is the picture with everyone in it.
    func testTheSecondPicturesCost() throws {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CIContext(options: [.workingColorSpace: srgb, .outputColorSpace: srgb, .cacheIntermediates: false])
        let drawing = ShotDrawing()
        let bounds = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let pool = try XCTUnwrap(StageBufferPool(size: bounds.size))
        let picture = CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720))
        for people in [2, 9] {
            var made = ShotDrawing.Inputs(sources: sources(people, screen: false))
            made.ownerName = "You"
            for id in 1..<people {
                made.pictures[.person(UInt32(id))] = picture
                made.names[UInt32(id)] = "Guest \(id)"
            }
            var run = Run(sources: sources(people, screen: false), people: people, screen: false)
            var one: [Double] = [], two: [Double] = []
            for tick in 0..<150 {
                let both = run.step(Double(tick) / 20, separate: true, mode: .justMe)
                func time(_ shots: [ResolvedShot]) -> Double {
                    let began = CFAbsoluteTimeGetCurrent()
                    for shot in shots {
                        guard let buffer = pool.make() else { continue }
                        context.render(drawing.picture(of: shot, made), to: buffer, bounds: bounds, colorSpace: srgb)
                        // Waits for the graphics processor.
                        CVPixelBufferLockBaseAddress(buffer, .readOnly)
                        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
                    }
                    return (CFAbsoluteTimeGetCurrent() - began) * 1000
                }
                let alone = time([both.recording.shot]), with = time([both.recording.shot, both.mine.shot])
                if tick >= 30 { one.append(alone); two.append(with) }
            }
            one.sort(); two.sort()
            let added = two[two.count / 2] - one[one.count / 2]
            print(String(format: "day18 second picture, %d people: recording alone %.2f ms, both %.2f ms, added %.2f ms "
                         + "(medians); p95 both %.2f ms", people, one[one.count / 2], two[two.count / 2], added,
                         two[two.count * 95 / 100]))
        }
    }
}
