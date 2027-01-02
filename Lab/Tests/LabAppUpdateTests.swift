//
//  The Lab app's own updates (docs/specs/lab-web.md LW13): which copies look, when the card waits, what it says, that
//  nothing of it is Greenroom's, and that the release script stops without the key. No Sparkle, no network, no Keychain.
//  Renders: TEST_RUNNER_LAB_UPDATE_RENDERS=<folder> xcodebuild test -only-testing:GreenroomLabTests/LabAppUpdateTests
//

import AppKit
import SwiftUI
import XCTest

@MainActor
final class LabAppUpdateTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private final class Actions: LabAppUpdateActions {
        var updates = 0, putOffs = 0
        func update() { updates += 1 }
        func putOff() { putOffs += 1 }
    }

    private func plist(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: repo.appendingPathComponent(path))
        return try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testOnlyAReleasedCopyWithAKeyLooks() {
        let released = "/Applications/Greenroom Lab.app"
        XCTAssertTrue(LabAppUpdateRules.on(debug: false, bundlePath: released, publicKey: "key"))
        XCTAssertFalse(LabAppUpdateRules.on(debug: true, bundlePath: released, publicKey: "key"))
        XCTAssertFalse(LabAppUpdateRules.on(debug: false, bundlePath: released, publicKey: ""))
        XCTAssertFalse(LabAppUpdateRules.on(debug: false, bundlePath: released, publicKey: nil))
        for built in ["/x/.build/LabDerivedData/Build/Products/Release/Greenroom Lab.app",
                      "/x/Library/Developer/Xcode/DerivedData/Lab-abc/Build/Products/Release/Greenroom Lab.app",
                      "/x/Build/Products/Release/Greenroom Lab.app"] {
            XCTAssertFalse(LabAppUpdateRules.on(debug: false, bundlePath: built, publicKey: "key"), built)
        }
    }

    func testTheCardWaitsForASessionARecordingAndAnUpload() {
        XCTAssertTrue(LabAppUpdateRules.busy(recording: true, session: false, upload: false))
        XCTAssertTrue(LabAppUpdateRules.busy(recording: false, session: true, upload: false))
        XCTAssertTrue(LabAppUpdateRules.busy(recording: false, session: false, upload: true))
        XCTAssertFalse(LabAppUpdateRules.busy(recording: false, session: false, upload: false))
        let steps: [LabAppUpdateStep] = [.checking, .found(version: "2", notes: []), .downloading(0.5), .preparing(nil), .ready(version: "2"), .installing, .upToDate, .failed]
        for step in steps {
            XCTAssertNil(LabAppUpdateRules.card(step: step, busy: true, tooOld: true, updatesOn: true), "\(step)")
            XCTAssertNotNil(LabAppUpdateRules.card(step: step, busy: false, tooOld: false, updatesOn: true), "\(step)")
        }
        XCTAssertNil(LabAppUpdateRules.card(step: .none, busy: false, tooOld: false, updatesOn: true))
    }

    func testWhatTheCardSays() {
        let found = LabAppUpdateRules.card(step: .found(version: "0.2.0", notes: ["One"]), busy: false, tooOld: false, updatesOn: true)
        XCTAssertEqual([found?.title, found?.primary, found?.secondary], ["Greenroom Lab 0.2.0 is here", "Update and restart", "Later"])
        XCTAssertEqual(found?.notes, ["One"])
        let refused = LabAppUpdateRules.card(step: .none, busy: false, tooOld: true, updatesOn: true)
        XCTAssertEqual([refused?.title, refused?.primary], ["Update Greenroom Lab to go on", "Update and restart"])
        // A copy that cannot update says so and offers nothing that would not work.
        XCTAssertNil(LabAppUpdateRules.card(step: .none, busy: false, tooOld: true, updatesOn: false)?.primary)
        XCTAssertEqual(LabAppUpdateRules.card(step: .upToDate, busy: false, tooOld: true, updatesOn: true)?.primary, "Look again")
        XCTAssertNil(LabAppUpdateRules.card(step: .upToDate, busy: false, tooOld: false, updatesOn: true)?.primary)
    }

    func testReleaseNotesBecomeShortPlainLines() {
        XCTAssertEqual(LabAppUpdateRules.notes("<h2>New</h2><ul><li>Draw &amp; point</li><li> <b>Faster</b> start</li></ul>"),
                       ["New", "Draw & point", "Faster start"])
        XCTAssertEqual(LabAppUpdateRules.notes("- One\n\n* Two\n3", limit: 2), ["One", "Two"])
        XCTAssertEqual(LabAppUpdateRules.notes("<style>li{x}</style><p>Only this</p>"), ["Only this"])
        XCTAssertEqual(LabAppUpdateRules.notes(nil), [])
    }

    func testLaterClosesTheCardAndARefusalIsNotSaidAgainUntilAsked() {
        let model = LabAppUpdateModel(updatesOn: true), actions = Actions()
        model.actions = actions
        model.refused()
        XCTAssertEqual(model.card?.title, "Update Greenroom Lab to go on")
        model.pressPrimary()
        XCTAssertEqual(actions.updates, 1)
        model.pressSecondary()
        XCTAssertNil(model.card)
        XCTAssertEqual(actions.putOffs, 1)
        model.refused()
        XCTAssertNil(model.card)
        model.askedAgain()
        model.refused()
        XCTAssertNotNil(model.card)
    }

    func testOnlyLabsOwnRefusalOfThisVersionAsksForAnUpdate() {
        let mine = Data(#"{"error":"lab_update_required","minVersion":"0.2.0"}"#.utf8)
        XCTAssertTrue(LabService.refusesThisVersion(426, mine))
        XCTAssertFalse(LabService.refusesThisVersion(400, mine))
        XCTAssertFalse(LabService.refusesThisVersion(426, Data(#"{"error":"update_required"}"#.utf8)))
        XCTAssertEqual(LabService.line426(Data()), LabService.oldServerLine)
        XCTAssertEqual(LabService.line426(mine), "Update Greenroom Lab to go on.")
    }

    func testTheFeedAndTheKeyAreNeverGreenrooms() throws {
        let lab = try plist("Lab/App/Info.plist")
        XCTAssertEqual(lab["SUFeedURL"] as? String, "https://sibhimanyu.github.io/greenroom/lab/appcast.xml")
        // Greenroom's, written here: Lab is tested without Greenroom's files.
        XCTAssertNotEqual(lab["SUFeedURL"] as? String, "https://sibhimanyu.github.io/greenroom/appcast.xml")
        XCTAssertNotEqual(lab["SUPublicEDKey"] as? String, "BaTWPfK1RvQAZv5RWFLbWaVkZ/KEN2umYzl0/Zvmkjw=")
        XCTAssertEqual(lab["SUScheduledCheckInterval"] as? Int, 86400)
        XCTAssertEqual(lab["SUAllowsAutomaticUpdates"] as? Bool, false)
    }

    /// A home with no key: the script must stop before it builds, signs or changes anything.
    func testTheReleaseScriptStopsWithoutTheKey() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lab-release-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let notes = home.appendingPathComponent("notes.md")
        try Data("- x\n".utf8).write(to: notes)
        let run = Process(), out = Pipe()
        run.executableURL = URL(fileURLWithPath: "/bin/bash")
        run.arguments = [repo.appendingPathComponent("Lab/scripts/release-app.sh").path, "9.9.9", notes.path]
        run.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        run.standardInput = FileHandle.nullDevice
        run.standardOutput = out
        run.standardError = out
        try run.run()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        run.waitUntilExit()
        XCTAssertEqual(run.terminationStatus, 1)
        XCTAssertTrue(said.contains("no key"), said)
    }

    func testRenders() throws {
        guard let path = ProcessInfo.processInfo.environment["LAB_UPDATE_RENDERS"] else { throw XCTSkip("renders are made when asked") }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.changeCurrentDirectoryPath(repo.path)   // LabFont reads the font beside the repo's sources
        XCTAssertTrue(LabFont.isAvailable)
        let notes = ["Record a session without the microphone.", "The laptop\u{2019}s set-up is one window now, from name to ready.", "Fixes for recordings cut short by a full disk."]
        let shown: [(String, LabAppUpdateStep, Bool)] = [
            ("found", .found(version: "0.2.0", notes: notes), false), ("checking", .checking, false), ("downloading", .downloading(0.6), false),
            ("ready", .ready(version: "0.2.0"), false), ("up-to-date", .upToDate, false), ("failed", .failed, false), ("too-old", .none, true),
        ]
        for (name, step, tooOld) in shown {
            let content = try XCTUnwrap(LabAppUpdateRules.card(step: step, busy: false, tooOld: tooOld, updatesOn: true))
            let host = NSHostingView(rootView: LabAppUpdateCard(content: content).labBase().padding(30).background(LabColor.quiet))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame.offsetBy(dx: -20000, dy: -20000), styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = host
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
            window.contentView = nil
        }
    }
}
