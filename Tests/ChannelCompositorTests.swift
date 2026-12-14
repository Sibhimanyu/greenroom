import CoreImage
import CoreMedia
import CoreVideo
import XCTest

// Spec: studio-recording R96 (a share plate that was let go does not draw its old picture when it is picked up again)
final class ChannelCompositorTests: XCTestCase {
    private final class FakeStage: StageLayerSource {
        var sinks: [StageLayerSink] = []
        func addLayerSink(_ sink: StageLayerSink) { sinks.append(sink) }
        func removeLayerSink(_ sink: StageLayerSink) { sinks.removeAll { $0 === sink } }
    }

    private final class Catch: StageFrameSink {
        let lock = NSLock()
        private var n = 0
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.lock(); n += 1; lock.unlock() }
    }

    private func layerFrame(screen: CIImage?) -> StageLayerFrame {
        let scene = LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil, screenSize: screen?.extent.size,
                               cameraSize: nil, whiteboardMode: false, marksPresent: false, canvas: CGSize(width: 1920, height: 1080))
        return StageLayerFrame(time: CMClockGetTime(CMClockGetHostTimeClock()), screen: screen, screenSeq: 1, marks: nil,
                               camera: nil, cameraPTS: nil, mask: nil, scene: scene)
    }

    private func wait(_ seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testAPlateLetGoDoesNotDrawItsOldScreenWhenPickedUpAgain() {
        let stage = FakeStage()
        let plate = ChannelCompositor(kind: .sharePlate, upstream: stage)
        let first = Catch()
        plate.addSink(first)
        plate.stageDidCompose(layerFrame(screen: CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))))
        wait(2) { first.count > 0 }
        XCTAssertGreaterThan(first.count, 0, "the screen was drawn while it was shared")

        plate.removeSink(first)   // the share ended: nothing is attached any more
        let second = Catch()
        plate.addSink(second)     // the next share starts; the Stage has not said anything yet
        wait(0.6) { second.count > 0 }
        XCTAssertEqual(second.count, 0, "the old window's picture must not go out as the new share's first frame")
    }
}
