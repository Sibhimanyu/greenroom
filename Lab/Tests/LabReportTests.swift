import AVFoundation
import AppKit
import XCTest

final class LabReportTests: XCTestCase {
    private var root: URL!
    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("LabReportTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // MARK: HTML

    private let pixel = LabReportImage(data: Data([1, 2, 3]), width: 4, height: 3)

    func testEveryWordFromAPersonOrAMachineIsEscaped() {
        let bad = "<script>x</script> \"a\" & 'b'"
        var machine = LabReportMachine(tester: bad, name: "n" + bad)
        machine.moments = [LabReportMomentGroup(group: .other, moments: [LabReportMoment(ms: 0, text: bad)])]
        machine.clickMap = pixel
        let take = LabReportTake(title: bad, notes: [LabReportNote(ms: 0, text: bad, tester: bad, stills: [LabReportStill(label: bad, image: pixel)])],
                                 machines: [machine, LabReportMachine(tester: "B", name: "B")],
                                 transcript: [LabReportSegment(speaker: bad, startMs: 0, endMs: nil, text: bad)])
        let html = LabReportHTML.build(LabReport(title: bad, date: bad, takes: [take]))
        XCTAssertFalse(html.contains("<script>x"))
        XCTAssertFalse(html.contains("'b'</"))
        XCTAssertTrue(html.contains("&lt;script&gt;x&lt;/script&gt; &quot;a&quot; &amp; &#39;b&#39;"))
    }

    func testSectionsShowOnlyWhenThereIsSomething() {
        let bare = LabReportHTML.build(LabReport(title: "T", date: "today", takes: [LabReportTake(title: "Take 1")]))
        XCTAssertTrue(bare.contains("01 \u{00B7} Notes"))
        XCTAssertTrue(bare.contains("No notes were written"))
        for absent in ["Heatmaps", "Moments", "Transcript", "<img", "<table", "<details"] { XCTAssertFalse(bare.contains(absent), absent) }

        var machine = LabReportMachine(tester: "Ana", name: "Lab Mac")
        machine.moments = [LabReportMomentGroup(group: .problem, moments: [LabReportMoment(ms: 65_000, text: "Lost the link")])]
        let full = LabReportHTML.build(LabReport(title: "T", date: "today", takes: [
            LabReportTake(title: "Take 1", machines: [machine], transcript: [LabReportSegment(speaker: "Ana", startMs: 0, endMs: 1, text: "Hi")])]))
        XCTAssertTrue(full.contains("02 \u{00B7} Moments"), "numbers follow the sections that are there")
        XCTAssertTrue(full.contains("03 \u{00B7} Transcript"))
        XCTAssertTrue(full.contains("<details>"), "the transcript starts closed")
        XCTAssertTrue(full.contains("<time>1:05</time>"))
    }

    func testNothingIsFetched() {
        let html = LabReportHTML.build(LabReport(title: "T", date: "", takes: []))
        XCTAssertTrue(html.contains("default-src 'none'"))
        for marker in ["http://", "https://", "@import", "url(", "<link"] { XCTAssertFalse(html.contains(marker), marker) }
        XCTAssertTrue(html.contains("Nothing was recorded"))
    }

    // MARK: Counts and transcript

    func testCountsPerMachineIncludeWhatWasForEverybody() {
        let events = [LabEventRules.control(.controlStart, at: 1, device: "a"), LabEventRules.talk(true, target: LabEventRules.allTarget, at: 2),
                      LabEventRules.talk(true, target: "b", at: 3), LabEventRules.simple(.linkLost, at: 4, device: "b")]
        XCTAssertEqual(LabReportCounts.of(events), LabReportCounts(notes: 0, takeovers: 1, talkBacks: 2, problems: 1, clicks: 0))
        XCTAssertEqual(LabReportCounts.of(events, device: "a"), LabReportCounts(notes: 0, takeovers: 1, talkBacks: 1, problems: 0, clicks: 0))
    }

    func testTranscriptIsReadTolerantly() {
        let wrapped = #"{"segments":[{"speaker":"b","start":4.5,"end":6,"text":" Later "},{"speaker":"control","startMs":1000,"text":"Go on"},{"start":1,"text":""},{"text":"no time"},7]}"#
        XCTAssertEqual(LabReportRules.transcript(Data(wrapped.utf8), names: ["b": "Ben"]), [
            LabReportSegment(speaker: "Control room", startMs: 1000, endMs: nil, text: "Go on"),
            LabReportSegment(speaker: "Ben", startMs: 4500, endMs: 6000, text: "Later"),
        ])
        XCTAssertEqual(LabReportRules.transcript(Data(#"[{"start":"2","text":"x"}]"#.utf8)).first?.speaker, "Speaker")
        for junk in ["", "nonsense", "{}", "\"a\""] { XCTAssertTrue(LabReportRules.transcript(Data(junk.utf8)).isEmpty, junk) }
    }

    // MARK: From disk

    private func session(_ names: [String]) throws -> (URL, LabSessionFile) {
        let store = LabSessionStore(root: root)
        let devices = names.enumerated().map { LabSessionDevice(id: "d\($0.offset)", name: $0.element, label: ["Ana", "Ben", "Chi"][$0.offset]) }
        let file = LabSessionFile(name: "Checkout test", createdAt: Date(timeIntervalSince1970: 1_797_000_000), devices: devices)
        let folder = store.folder("Checkout test")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertTrue(store.save(file, in: "Checkout test"))
        return (folder, file)
    }

    private func addNote(_ text: String, at ms: Int, device: String?, take: String, in folder: URL) -> LabEvent {
        let note = ScreenroomNote(atMs: ms, text: text, markedAt: Date(), timedFrom: take)
        ScreenroomNotesFile.append(note, in: folder)
        return LabEventRules.note(id: note.id.uuidString, at: ms, device: device)
    }

    func testATakeWithNoVideoStillMakesAReport() async throws {
        let (folder, _) = try session(["Lab Mac"])
        let take = LabTakeFiles.takeURL(name: "Take 1", in: folder)
        let events = [addNote("Missed the button", at: 4000, device: "d0", take: "Take 1", in: folder),
                      LabEventRules.control(.controlStart, at: 9000, device: "d0")]
        LabEventStore.finish(events, for: take)
        // Typed text is never in the log; the keys file beside it is never read.
        let keys = RecordingEvents(clicks: [.init(t: 2, x: 0.5, y: 0.5)], keys: [.init(t: 3, text: "hunter2")])
        try JSONEncoder().encode(keys).write(to: LabTakeFiles.eventsURL(device: "Lab Mac", for: take))

        let report = await LabReportCollect.collect(folder: folder, title: "Checkout test", takes: [(name: "Take 1", title: "Take 1")])
        let t = try XCTUnwrap(report.takes.first)
        XCTAssertEqual(t.counts, LabReportCounts(notes: 1, takeovers: 1, talkBacks: 0, problems: 0, clicks: 1))
        XCTAssertEqual(t.durationMs, 9000)
        XCTAssertEqual(t.notes.first?.tester, "Ana")
        XCTAssertTrue(t.notes.first?.stills.isEmpty == true)
        XCTAssertNotNil(t.machines.first?.clickMap, "drawn over a plain plate")
        XCTAssertNil(t.machines.first?.pointerMap)
        XCTAssertTrue(t.transcript.isEmpty)
        XCTAssertFalse(LabReportHTML.build(report).contains("hunter2"))
    }

    /// A two-machine session with made-up screens. Set TEST_RUNNER_LAB_REPORT_SAMPLE to a folder to keep the HTML.
    func testSampleReportFromRecordedFiles() async throws {
        let (folder, _) = try session(["Lab Mac 1", "Lab Mac 2"])
        let take = LabTakeFiles.takeURL(name: "Take 1", in: folder)
        for (i, name) in ["Lab Mac 1", "Lab Mac 2"].enumerated() {
            let dir = LabTakeFiles.layersFolder(device: name, for: take)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try await writeScreen(dir.appendingPathComponent("screen.mp4"), seconds: 40, variant: i)
        }
        var events = [LabEventRules.simple(.recordingStart, at: 0)]
        events[0].payload.wall = 1_797_000_060_000
        events.append(addNote("Looked for the discount code field for a long time. Said it should be next to the total.", at: 8000, device: "d0", take: "Take 1", in: folder))
        events.append(addNote("Both finished the address step without help.", at: 21_000, device: nil, take: "Take 1", in: folder))
        events.append(addNote("Pressed Pay twice. No feedback after the first press.", at: 33_000, device: "d1", take: "Take 1", in: folder))
        events += [LabEventRules.talk(true, target: "d0", at: 11_000), LabEventRules.talk(false, target: "d0", at: 14_000),
                   LabEventRules.control(.controlStart, at: 15_000, device: "d0"), LabEventRules.control(.controlEnd, at: 19_000, device: "d0"),
                   LabEventRules.simple(.linkLost, at: 24_000, device: "d1"), LabEventRules.simple(.linkRegained, at: 27_000, device: "d1"),
                   LabEventRules.simple(.permissionDenied, at: 29_000, device: "d1", detail: "accessibility"),
                   LabEventRules.simple(.recordingStop, at: 40_000)]
        LabEventStore.finish(events, for: take)
        for (i, name) in ["Lab Mac 1", "Lab Mac 2"].enumerated() {
            var track = LabPointerTrack()
            for n in 0..<380 {
                let a = Double(n) / 30
                track.t.append(n * 100)
                track.x.append(0.5 + 0.28 * sin(a * (1 + 0.3 * Double(i))) * cos(a / 3))
                track.y.append(0.5 + 0.3 * sin(a * 0.7))
            }
            track.clicks = [(3, 0.30, 0.40), (8, 0.72, 0.36), (9, 0.73, 0.37), (21, 0.32, 0.55), (33, 0.73, 0.78), (34, 0.735, 0.785), (35, 0.73, 0.79)]
                .map { LabPointerClick(t: $0.0 * 1000, x: $0.1 + Double(i) * 0.02, y: $0.2, button: "left") }
            LabPointerStore.finish(track, device: name, for: take)
        }
        let transcript = #"{"segments":[{"speaker":"Lab Mac 1","start":6.2,"end":9.0,"text":"Where do I put the code?"},{"speaker":"control","start":11.3,"end":13.8,"text":"Take your time. Say what you expected to see."},{"speaker":"Lab Mac 2","start":34.0,"end":36.1,"text":"Did that go through? I will press it again."}]}"#
        try Data(transcript.utf8).write(to: folder.appendingPathComponent("Take 1.transcript.json"))

        let report = await LabReportCollect.collect(folder: folder, title: "Checkout test", takes: [(name: "Take 1", title: "Take 1")],
                                                    locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "Asia/Kolkata")!)
        let t = try XCTUnwrap(report.takes.first)
        XCTAssertEqual(t.notes.map(\.stills.count), [1, 2, 1])
        XCTAssertEqual(t.notes.map(\.tester), ["Ana", nil, "Ben"])
        XCTAssertEqual(t.counts, LabReportCounts(notes: 3, takeovers: 1, talkBacks: 1, problems: 2, clicks: 14))
        XCTAssertTrue(t.machines.allSatisfy { $0.clickMap != nil && $0.pointerMap != nil })
        XCTAssertEqual(t.transcript.map(\.speaker), ["Ana", "Control room", "Ben"])
        let html = LabReportHTML.build(report)
        if let out = ProcessInfo.processInfo.environment["LAB_REPORT_SAMPLE"] {
            try Data(html.utf8).write(to: URL(fileURLWithPath: out).appendingPathComponent("sample-report.html"))
        }

        // A screen hidden in the player is left out.
        let store = LabSessionStore(root: root)
        var file = try XCTUnwrap(store.file(in: "Checkout test"))
        file.setView(LabTakeView(hideScreen: ["Lab Mac 1"]), take: "Take 1")
        store.save(file, in: "Checkout test")
        let hidden = await LabReportCollect.collect(folder: folder, title: "Checkout test", takes: [(name: "Take 1", title: "Take 1")])
        XCTAssertEqual(hidden.takes.first?.notes.map(\.stills.count), [0, 1, 1])
    }

    /// A drawn shop checkout page, one picture a second.
    private func writeScreen(_ url: URL, seconds: Int, variant: Int) async throws {
        let width = 1280, height = 800
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                           AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for s in 0..<seconds {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let b = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(b, [])
            let ctx = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(b), width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            draw(ctx, second: s, variant: variant)
            CVPixelBufferUnlockBaseAddress(b, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            XCTAssertTrue(adaptor.append(b, withPresentationTime: CMTime(value: Int64(s), timescale: 1)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1))
        await writer.finishWriting()
    }

    private func draw(_ ctx: CGContext, second: Int, variant: Int) {
        func box(_ x: Int, _ top: Int, _ w: Int, _ h: Int, _ grey: CGFloat) {
            ctx.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey + 0.01, alpha: 1))
            ctx.fill(CGRect(x: x, y: 800 - top - h, width: w, height: h))
        }
        func text(_ s: String, _ x: Int, _ top: Int, _ size: CGFloat, white: Bool = false) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold),
                                                       .foregroundColor: white ? NSColor.white : NSColor.darkGray])
                .draw(at: CGPoint(x: CGFloat(x), y: CGFloat(800 - top) - size * 1.3))
            NSGraphicsContext.restoreGraphicsState()
        }
        box(0, 0, 1280, 800, 0.95)
        box(0, 0, 1280, 72, 1)
        text(variant == 0 ? "Acme Shop" : "Acme Shop (new layout)", 48, 20, 26)
        text("Checkout", 160, 120, 34)
        for (i, label) in ["Name", "Address", "City", "Card number"].enumerated() {
            text(label, 160, 200 + i * 100, 18)
            box(160, 228 + i * 100, 520, 52, 1)
            if second > 4 + i * 6 { box(176, 246 + i * 100, 180 + i * 50, 16, 0.6) }
        }
        box(780, 200, 340, 460, 1)
        text("Order summary", 808, 224, 22)
        for i in 0..<3 { box(808, 290 + i * 48, 200, 18, 0.85); box(1040, 290 + i * 48, 52, 18, 0.85) }
        text("Total  \u{20B9}2,340", 808, 448, 26)
        box(808, 590, 284, 52, second >= 33 ? 0.45 : 0.2)
        text("Pay now", 908, 602, 20, white: true)
    }
}
