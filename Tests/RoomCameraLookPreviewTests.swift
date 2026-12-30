import CoreVideo
import XCTest

/// The Settings page's own picture with a background on it. A phone-backed camera fed with made-up pictures: no
/// camera is opened. Nobody is in them, so all of a finished picture is what goes behind a person.
final class RoomCameraLookPreviewTests: XCTestCase {
    private var publisher: CutoutPublisher?
    private var opened = 0
    private var file: URL?

    override func tearDown() {
        CameraBackgroundLibrary.roomPicture = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        super.tearDown()
    }

    private func made() -> CameraLookPreview {
        CameraLookPreview { [unowned self] uid in
            let p = CutoutPublisher(phoneSlot: 0, uid: uid)
            DispatchQueue.main.sync { publisher = p; opened += 1 }
            return p
        }
    }

    /// Plain blue.
    private func blue() -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
        for i in 0..<(CVPixelBufferGetBytesPerRow(buffer) / 4 * 180) { base[i] = 0xFF00_00FF }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    /// A red picture as the room's own, under `key`.
    private func redPicture(_ key: String) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("look-\(UUID().uuidString).png")
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 18))
        try CIContext().writePNGRepresentation(of: red, to: url, format: .RGBA8,
                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        file = url
        CameraBackgroundLibrary.roomPicture = { $0 == key ? url : nil }
    }

    private func middle(_ image: CGImage) -> (red: UInt8, blue: UInt8) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        return (pixel[0], pixel[2])
    }

    private func feed(until done: () -> Bool) {
        let end = Date().addingTimeInterval(30)
        while Date() < end, !done() {
            publisher?.submit(blue())
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
    }

    func testNoCameraOpensNothing() {
        let preview = made()
        preview.run(camera: nil, background: .blur, image: "")
        preview.run(camera: nil, background: .normal, image: "")
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(opened, 0)
        XCTAssertNil(preview.picture)
    }

    /// The camera as it is, then a background chosen: the plain picture held is gone at once, and none comes back.
    func testChoosingABackgroundTakesThePlainPictureAway() throws {
        try redPicture("mine")
        let preview = made()
        preview.run(camera: "cam", background: .normal, image: "")
        feed { preview.picture != nil }
        XCTAssertGreaterThan(middle(try XCTUnwrap(preview.picture)).blue, 200)
        preview.run(camera: "cam", background: .image, image: "mine")
        XCTAssertNil(preview.picture)
        var plain = 0
        feed {
            if let shown = preview.picture, middle(shown).blue > 200 { plain += 1 }
            return preview.picture.map { middle($0).red > 200 } ?? false
        }
        XCTAssertEqual(plain, 0)
        XCTAssertNotNil(preview.picture)
        XCTAssertEqual(opened, 1)
    }

    func testTheChosenPictureIsShownAndChangesAtOnceWithoutReopening() throws {
        try redPicture("mine")
        let preview = made()
        preview.run(camera: "cam", background: .image, image: "mine")
        XCTAssertNil(preview.picture)
        feed { preview.picture != nil }
        let first = try XCTUnwrap(preview.picture)
        XCTAssertGreaterThan(middle(first).red, 200)
        XCTAssertLessThan(middle(first).blue, 60)
        // Blurred: the plain blue camera, blurred, is blue.
        preview.run(camera: "cam", background: .blur, image: "mine")
        feed { preview.picture.map { middle($0).blue > 200 } ?? false }
        XCTAssertGreaterThan(middle(try XCTUnwrap(preview.picture)).blue, 200)
        XCTAssertEqual(opened, 1)
    }

    func testStoppingClearsThePictureAndNothingLateComesBack() throws {
        let preview = made()
        preview.run(camera: "cam", background: .blur, image: "")
        feed { preview.picture != nil }
        XCTAssertNotNil(preview.picture)
        publisher?.submit(blue())
        preview.stop()
        XCTAssertNil(preview.picture)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertNil(preview.picture)
    }
}
