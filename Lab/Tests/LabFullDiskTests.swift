import AVFoundation
import XCTest

/// What a take keeps when the disk runs out: the video already recorded, and the logs that were written as it ran.
final class LabFullDiskTests: XCTestCase {
    private var dir: URL!
    private var take: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("LabFullDiskTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        take = LabTakeFiles.takeURL(name: "Take 1", in: dir)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testUnderTwoGigabytesTheVideoIsClosedNotDeleted() async throws {
        let clock = LabTakeClock()
        clock.begin(at: LabTakeClock.hostNow())
        let recorder = LabRecorder(session: dir, takeName: "Take 1", devices: [LabRecordedDevice(id: "d1", name: "Lab-01", folderName: "Lab-01")],
                                   clock: clock, freeBytes: { 1_000_000_000 })
        let asked = expectation(description: "the console is asked to stop")
        asked.assertForOverFulfill = false
        recorder.onStorage = { if $0 == .stop { asked.fulfill() } }
        recorder.start()
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        recorder.picture(LabPicture(buffer: try XCTUnwrap(buffer), hostTime: LabTakeClock.hostNow()), track: .screen, device: "d1")
        await fulfillment(of: [asked], timeout: 15)
        // A stop that is slow to come: the layers' own check, every 5 s, has had its turn as well.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        _ = await recorder.stop(at: LabTakeClock.hostNow())

        let screen = LabTakeFiles.layersFolder(device: "Lab-01", for: take).appendingPathComponent("screen.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: screen.path))
        let length = try await AVURLAsset(url: screen).load(.duration)
        XCTAssertGreaterThan(length.seconds, 4)
    }

    /// A folder where the final file should go makes its write fail, as a full disk does.
    func testTheLiveEventsStayWhenTheFinalFileCannotBeWritten() throws {
        let event = LabEventRules.talk(true, target: "all", at: 5)
        LabEventStore.append(event, for: take)
        try block(LabTakeFiles.url(.eventsJSON, for: take))
        LabEventStore.finish([event], for: take)
        XCTAssertEqual(LabEventStore.load(for: take), [event])
    }

    func testTheLivePointerStaysWhenTheFinalFileCannotBeWritten() throws {
        LabPointerStore.append(try XCTUnwrap(LabPointerRules.line(position: 0, x: 0.1, y: 0.1)), device: "Pixel", for: take)
        try block(LabTakeFiles.pointerURL(device: "Pixel", for: take))
        LabPointerStore.finish(nil, device: "Pixel", for: take)
        XCTAssertEqual(LabPointerStore.load(device: "Pixel", for: take)?.t, [0])
    }

    private func block(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.appendingPathComponent("x"), withIntermediateDirectories: true)
    }
}
