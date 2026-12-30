import CoreMedia
import CoreVideo
import XCTest

/// Night 3: a room opens as soon as its camera has a picture, not at the next once-a-second status.
/// A phone-backed camera fed with made-up pictures: no camera is opened and no screen is captured.
final class RoomOpenSpeedTests: XCTestCase {
    private var feeding: Timer?

    override func tearDown() {
        feeding?.invalidate()
        PhoneCameraFeed.shared.setRoute(.nobody)
        super.tearDown()
    }

    private func wait(_ seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func started(atOnce: Bool) throws -> StageCompositor {
        let stage = try XCTUnwrap(StageCompositor(size: CGSize(width: 640, height: 360)))
        stage.reportsStartAtOnce = atOnce
        var share = ShareTarget()
        share.kind = .nothing
        stage.start(StageConfiguration(layout: StageLayout(showsContent: false, showsCamera: true), share: share,
                                       cameraBackground: .normal, cameraUIDs: [Camera2Rules.wifiPhoneUID]))
        addTeardownBlock { stage.stop() }
        return stage
    }

    private func feed() {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let picture = made!
        PhoneCameraFeed.shared.setRoute(.stage)
        feeding = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in PhoneCameraFeed.shared.send(picture) }
    }

    /// Seconds from the camera's first picture to the status saying it is live.
    private func delay(atOnce: Bool) throws -> TimeInterval {
        let stage = try started(atOnce: atOnce)
        wait(0.2) { false }   // the camera takes a moment
        XCTAssertNotEqual(stage.status.camerasLive.first, true)
        let began = Date()
        feed()
        wait(5) { stage.status.camerasLive.first == true }
        XCTAssertEqual(stage.status.camerasLive, [true])
        let took = Date().timeIntervalSince(began)
        feeding?.invalidate()
        stage.stop()
        wait(0.2) { false }
        return took
    }

    func testACameraThatComesInAMomentIsSaidAtOnce() throws {
        let before = try delay(atOnce: false)
        let after = try delay(atOnce: true)
        print(String(format: "Camera live said after %.2f s once a second, %.2f s at once", before, after))
        XCTAssertGreaterThan(before, 0.5)
        XCTAssertLessThan(after, 0.35)
    }

    func testACameraThatNeverComesIsNeverSaidToBeLive() throws {
        let stage = try started(atOnce: true)
        PhoneCameraFeed.shared.setRoute(.stage)
        wait(1.5) { stage.status.camerasLive.first == true }
        XCTAssertEqual(stage.status.camerasLive, [false])
    }
}
