import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Day 21: the whiteboard goes through the real Stage and program as your screen does, the others beside it, and
/// the place the room draws it over is the place the program really puts it. With `ROOM_STAGE_OUT` set, the
/// pictures are written there. No camera is opened and no screen is captured.
final class RoomBoardPictureTests: XCTestCase {
    private final class Catch: StageFrameSink {
        private let lock = NSLock()
        private var last: CVPixelBuffer?
        var frame: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return last }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.lock(); last = frame; lock.unlock() }
    }

    private let context = CIContext()

    /// The board is painted magenta here: nothing else in a room is.
    private func isMagenta(_ x: CGFloat, _ y: CGFloat) -> Bool {
        guard let buffer = mine.frame else { return false }
        let image = CIImage(cvPixelBuffer: buffer)
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: image.extent.width * x, y: image.extent.height * (1 - y), width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel[0] > 200 && pixel[1] < 60 && pixel[2] > 200
    }

    private var mine = Catch()

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    private func page(_ color: CGColor) -> CGImage {
        let c = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(color)
        c.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        return c.makeImage()!
    }

    private func check(call: Bool, people: Int) throws {
        mine = Catch()
        PresentationFeed.shared.reset()
        var facts = RoomFacts()
        facts.mode = call ? .meeting : .stage
        facts.ownerCameraOn = false
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        let names = ["Noor", "Maya", "Omar", "Nila"]
        let members = names.prefix(people - 1).enumerated().map {
            RoomMember(id: UInt32(7 + $0.offset), name: $0.element, videoOn: false, isMyself: false)
        }
        var room = RoomRules.make(RoomReading(members: members), facts)
        room.showsCameraOff = true

        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var share = ShareTarget()
        share.kind = .whiteboard
        let configured = StageConfiguration(layout: StageLayout(showsContent: true, showsCamera: false), share: share)
        var configuration = ProgramConfiguration()
        configuration.room = room
        // What the room picks for a screen with people, call or not (`RoomPeopleRules.scene`).
        configuration.shot = Shot(RoomPeopleRules.screenAndPeople)
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice()) { _ in }
        program.addMyViewSink(mine)
        defer {
            program.stop()
            stage.stop()
        }
        stage.start(configured)
        stage.setWhiteboardPage(page(CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)))
        // One at a time: several voices at once count as nobody new.
        let began = Date()
        func speak() {
            guard !talking.isEmpty else { return }
            program.noteActiveSpeakers([talking[Int(Date().timeIntervalSince(began) / 3) % talking.count]])
        }
        var box: CGRect?
        // As beside a shared screen, a guest is there once they have talked.
        let talking = members.map(\.id)
        wait {
            speak()
            box = RoomScreenBox.shared.box
            return box.map { $0.width < 0.9 && isMagenta($0.midX, $0.midY) } ?? false
        }
        // The tiles glide for 0.6 s.
        let settled = Date().addingTimeInterval(people > 2 ? 25 : 2.5)
        wait(30) {
            speak()
            return Date() > settled
        }
        let place = RoomBoardPlace.frame(box: RoomScreenBox.shared.box, alone: false, in: CGSize(width: 1, height: 1 ))
        let size = CGSize(width: 1920, height: 1080)
        let board = RoomBoardPlace.frame(box: RoomScreenBox.shared.box, alone: false, in: size)
        XCTAssertLessThan(board.width, size.width * 0.9, "room for the others: \(place)")
        for (x, y) in [(board.minX + 4, board.midY), (board.maxX - 4, board.midY), (board.midX, board.minY + 4), (board.midX, board.midY)] {
            XCTAssertTrue(isMagenta(x / size.width, y / size.height), "the board is here: \(board) at \(x), \(y)")
        }
        for (x, y) in [(board.minX - 6, board.midY), (board.maxX + 6, board.midY), (board.midX, board.maxY + 6)] {
            XCTAssertFalse(isMagenta(x / size.width, y / size.height), "and no further: \(board) at \(x), \(y)")
        }
        if let out = ProcessInfo.processInfo.environment["ROOM_STAGE_OUT"], call {
            stage.setWhiteboardPage(page(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)))
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            let image = CIImage(cvPixelBuffer: try XCTUnwrap(mine.frame))
            let url = URL(fileURLWithPath: out).appendingPathComponent("board-program-\(people).png")
            try context.writePNGRepresentation(of: image, to: url, format: .RGBA8,
                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            let said = RoomScreenBox.shared.box ?? .zero
            try "\(said.minX) \(said.minY) \(said.width) \(said.height)".write(
                to: url.deletingPathExtension().appendingPathExtension("box"), atomically: true, encoding: .utf8)
        }
    }

    func testBoardBesideOneGuest() throws { try check(call: true, people: 2) }
    func testBoardBesideFourGuests() throws { try check(call: true, people: 5) }
    func testBoardBesideYourOwnTileWithoutACall() throws { try check(call: false, people: 2) }
}
