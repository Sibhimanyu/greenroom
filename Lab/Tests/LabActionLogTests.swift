//
//  LabActionLogTests.swift
//
//  Every action in the take's log, the session's log export, and "Ask on <machine>", with fake connections.
//
import XCTest

private final class Connection: LabAgentConnection {
    let deviceID = "d1"
    var commands: [LabHostCommand] = []
    func connect(sink: LabMediaSink) {}
    func disconnect() {}
    func send(_ command: LabHostCommand) { commands.append(command) }
    var controlStarts: Int { commands.filter { $0 == .control(on: true) }.count }
}

private final class Commanding: LabCommanding {
    var sent: [LabCommand] = []
    var result = CommandOutcome(requestID: "r", name: "", ok: true)
    func run(_ command: LabCommand, progress: (@Sendable (LabTestProgress) -> Void)?) async -> LabCommandResult {
        sent.append(command)
        progress?(StepProgress(requestID: "r", phase: "prepare", step: "volume", status: .ok, index: 1, total: 1))
        return result
    }
}

private final class SilentMic: LabTalkMicSource {
    var onBlock: (([Float], Double) -> Void)?
    var onProblem: ((String) -> Void)?
    func begin() {}
    func end() {}
}

final class LabCommandMappingTests: XCTestCase {
    /// One of every case. A new case also breaks `LabActionLog.entry`, which has no `default`.
    static let samples: [LabCommand] = [
        .lock, .displaySleep, .sleep, .restart, .shutDown, .logOut, .keepAwake(true), .listApps, .openApp(bundleID: "com.apple.Notes"),
        .openURL("https://user:secret@example.com/private?token=abc"), .quitApp(bundleID: "a"), .forceQuitApp(bundleID: "a"),
        .hideOtherApps(), .nightShift(true), .appearance(.dark), .selectDisplay(id: 2), .listAudioOutputs, .setAudioOutput(id: "x"),
        .setInputVolume(0.5), .doNotDisturb(true), .typeText("hunter2"), .setClipboard("hunter2"), .getClipboard,
        .prepare(LabPreset()), .finish(LabAfterTest()), .askPermission(.screen), .powerMode("low"), .displayWake,
    ]

    func testEveryCommandHasAnEvent() {
        let unsent: Set<LabCapability> = [.preview, .systemAudio, .pointer, .bluetooth]
        XCTAssertEqual(Set(Self.samples.map(\.capability)), Set(LabCapability.allCases).subtracting(unsent))
        for command in Self.samples {
            let entry = LabActionLog.entry(for: command)
            let event = LabActionLog.event(for: command, result: .init(requestID: "r", name: command.name, ok: true), at: 5, device: "d")
            XCTAssertEqual(event.kind, entry.kind, command.name)
            XCTAssertEqual(LabEventRules.category(event), entry.category, command.name)
            let text = LabTimelineRules.describe(event, deviceNames: ["d": "Lab-01"])
            XCTAssertTrue(text.contains("Lab-01"), text)
            XCTAssertFalse(text.hasPrefix("Sent \(command.name)"), "\(command.name) has no words of its own")
            XCTAssertFalse(LabTimelineRules.symbol(for: event).isEmpty)
        }
        XCTAssertEqual(Self.samples.filter { LabActionLog.entry(for: $0).automatic }, [.listApps, .listAudioOutputs])
    }

    func testEveryEventKindHasWordsAndASymbol() {
        for kind in LabEventKind.allCases {
            let event = LabEventRules.make(kind, at: 0, device: "d")
            XCTAssertFalse(LabTimelineRules.describe(event, deviceNames: [:]).isEmpty, kind.rawValue)
            XCTAssertFalse(LabTimelineRules.symbol(for: event).isEmpty, kind.rawValue)
            _ = LabEventRules.category(event)
        }
    }

    func testNothingTypedCopiedOrBehindAnAddressIsKept() throws {
        let failed = CommandOutcome(requestID: "r", name: "x", ok: false, code: "failed", reason: "could not type hunter2 secret abc",
                                    text: "hunter2")
        let secrets: [LabCommand] = [.typeText("hunter2"), .setClipboard("hunter2"), .getClipboard,
                                     .openURL("https://user:secret@example.com/private?token=abc")]
        for command in secrets {
            for result in [failed, .init(requestID: "r", name: "x", ok: true, text: "hunter2")] {
                let line = String(decoding: try XCTUnwrap(LabEventRules.jsonLine(LabActionLog.event(for: command, result: result, at: 0, device: "d"))), as: UTF8.self)
                for secret in ["hunter2", "secret", "private", "token", "abc"] { XCTAssertFalse(line.contains(secret), line) }
            }
        }
        XCTAssertEqual(LabActionLog.entry(for: secrets[3]).detail, "example.com")
    }
}

final class LabLogExportTests: XCTestCase {
    func testRowsCarryTakeAndWallTimeAndPausesDoNotCount() throws {
        var start = LabEventRules.simple(.recordingStart, at: 0); start.payload.wall = 1_000_000
        var resume = LabEventRules.simple(.recordingResume, at: 5_000); resume.payload.wall = 1_065_000
        let note = ScreenroomNote(atMs: 2_000, text: "=cmd, \"quoted\"", markedAt: Date())
        let events = [start, LabEventRules.note(id: note.id.uuidString, at: 2_000), resume,
                      LabEventRules.simple(.linkLost, at: 6_500, device: "d1", reason: "gone")]
        let rows = LabLogExport.rows(takes: [("Take 1", events, [note])], deviceNames: ["d1": "Lab-01"], timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(rows.map(\.event), ["recording.start", "note", "recording.resume", "link.lost"])
        XCTAssertEqual(rows.map(\.takeTime), ["00:00.000", "00:02.000", "00:05.000", "00:06.500"])
        XCTAssertEqual(rows[1].absoluteTime, "1970-01-01T00:16:42.000Z")
        XCTAssertEqual(rows[3].absoluteTime, "1970-01-01T00:17:46.500Z", "from the resume, not the start")
        XCTAssertEqual(rows[3].device, "Lab-01")
        XCTAssertEqual(rows[3].type, "device")
        XCTAssertEqual(rows[1].text, note.text)

        let csv = LabLogExport.csv(rows).components(separatedBy: "\r\n")
        XCTAssertEqual(csv[0], "take,take_time,take_ms,absolute_time,device,actor,type,event,text,ok,detail,tag")
        XCTAssertTrue(csv[2].contains("\"'=cmd, \"\"quoted\"\"\""), csv[2])
        XCTAssertEqual(csv.count, 6)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: LabLogExport.json(rows)) as? [[String: Any]])
        XCTAssertEqual(json.count, 4)
        XCTAssertEqual(json[3]["take_ms"] as? Int, 6_500)
        XCTAssertEqual(json[3]["absolute_time"] as? String, "1970-01-01T00:17:46.500Z")
    }

    func testATakeWithoutWallTimesHasNone() {
        let rows = LabLogExport.rows(takes: [("Take 1", [LabEventRules.talk(true, target: "all", at: 3_600_000)], [])], deviceNames: [:])
        XCTAssertNil(rows[0].absoluteTime)
        XCTAssertEqual(rows[0].takeTime, "1:00:00.000")
    }
}

@MainActor
final class LabActionFlowTests: XCTestCase {
    private var dir: URL!
    private var hub: LabDeviceHub!
    private var fleet: LabControlRoomModel!
    private let connection = Connection()
    private let commanding = Commanding()

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-actions-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0), LabPairedDevice(id: "d2", name: "Mac 2", pairedAt: 0)])
        hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        hub.commandingOverride = { [commanding] _ in commanding }
        let connection = connection
        fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                    talkMic: SilentMic(), connections: { $0 == "d1" ? connection : nil }, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 0
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func say(_ permissions: HelperPermissions) {
        hub.statusOverride["d1"] = LabAgentStatus(reachable: true, linked: true, system: "", permissions: permissions,
                                                  capabilities: ["permissions.ask", "power.lock"])
        hub.refreshStatuses()
        fleet.syncLinks()
    }

    private func stopAndLoad() async throws -> [LabEvent] {
        let take = LabTakeFiles.takeURL(name: try XCTUnwrap(fleet.takeName), in: try XCTUnwrap(fleet.folder))
        fleet.stopWithoutAsking()
        let end = Date().addingTimeInterval(60)
        while fleet.state != .idle, Date() < end { try await Task.sleep(nanoseconds: 50_000_000) }
        return LabEventStore.load(for: take)
    }

    func testATakeLogsWhatWasAlreadyOnAndWhatIsDoneInIt() async throws {
        say(HelperPermissions(screen: true, camera: false, mic: true, accessibility: true, input: true))
        let tile = fleet.tiles[0]
        fleet.beginTalk(to: "d1")
        fleet.setMuted(false, on: tile)
        fleet.setDrawing(true, on: tile)
        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .recording)

        fleet.endTalk()
        fleet.setMuted(true, on: tile)
        fleet.setDrawing(false, on: tile)
        fleet.takeControl(of: tile, fullScreen: false)
        fleet.handle(.streaming(preview: false), device: "d1")
        fleet.handle(.controlStarted, device: "d1")
        tile.captured = true
        fleet.sendKey(.spotlight, to: tile)
        fleet.sendTyped([LabKeyStroke("a")], to: tile)
        fleet.setControl(false, on: tile)
        _ = await hub.run(.lock, on: "d1")
        _ = await hub.run(.listApps, on: "d1")
        _ = await hub.run(.lock, on: "d2")   // not in the take
        _ = await hub.prepare("d1", preset: LabPreset()) { _ in }
        fleet.handle(.lost(reason: "Wi-Fi"), device: "d1")
        fleet.handle(.connected, device: "d1")
        fleet.handle(.source(name: "helper", connected: false, detail: "quit"), device: "d1")
        fleet.handle(.source(name: "helper", connected: true, detail: nil), device: "d1")
        say(HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true))
        fleet.pauseOrResume()
        fleet.pauseOrResume()

        let events = try await stopAndLoad()
        let atStart = events.filter { $0.t == 0 }.map(\.kind)
        for kind in [LabEventKind.recordingStart, .talkStart, .listenOn, .drawOn, .permissionDenied] { XCTAssertTrue(atStart.contains(kind), kind.rawValue) }
        let kinds = Set(events.map(\.kind))
        for kind in [LabEventKind.talkEnd, .listenOff, .drawOff, .controlRequested, .controlStart, .keyboardCaptured, .keysSent, .keysTyped,
                     .keyboardReleased, .controlEnd, .command, .testStep, .linkLost, .linkRegained, .helperRestarted, .permissionGranted,
                     .recordingPause, .recordingResume, .recordingStop] {
            XCTAssertTrue(kinds.contains(kind), kind.rawValue)
        }
        XCTAssertEqual(events.filter { $0.kind == .command }.map { $0.payload.command }, ["power.lock", "test.prepare"])
        XCTAssertEqual(events.first { $0.kind == .command }?.payload.ok, true)
        XCTAssertFalse(events.contains { $0.device == "d2" })
        XCTAssertTrue(events.allSatisfy { $0.payload.wall != nil })
    }

    func testControlRefusedForAccessibilityIsAskedAgainOnceItIsAllowed() {
        var p = HelperPermissions(screen: true, camera: true, mic: true, accessibility: false, input: true)
        say(p)
        let tile = fleet.tiles[0]
        fleet.takeControl(of: tile, fullScreen: false)
        fleet.handle(.streaming(preview: false), device: "d1")
        XCTAssertEqual(connection.controlStarts, 1)
        fleet.handle(.controlDenied("No Accessibility.", missing: .accessibility), device: "d1")
        XCTAssertEqual(tile.deniedPermission, .accessibility)
        say(p)
        XCTAssertEqual(connection.controlStarts, 1)
        p.accessibility = true
        say(p)
        XCTAssertEqual(connection.controlStarts, 2)
        XCTAssertNil(tile.deniedPermission)
        XCTAssertTrue(tile.controlPending)
    }

    func testGivingUpControlCancelsTheRetry() {
        var p = HelperPermissions()
        say(p)
        let tile = fleet.tiles[0]
        fleet.takeControl(of: tile, fullScreen: false)
        fleet.handle(.streaming(preview: false), device: "d1")
        fleet.handle(.controlDenied("No Accessibility.", missing: .accessibility), device: "d1")
        fleet.setControl(false, on: tile)
        p.accessibility = true
        say(p)
        XCTAssertEqual(connection.controlStarts, 1)
    }

    func testAskingSendsThePermissionSaysWhatHappenedAndIsLogged() async throws {
        say(HelperPermissions())
        fleet.record(["d1"])
        commanding.result = CommandOutcome(requestID: "r", name: "permissions.ask", ok: true, text: "card")
        _ = await fleet.askPermission(.microphone, on: fleet.tiles[0])
        XCTAssertEqual(commanding.sent, [.askPermission(.microphone)])
        XCTAssertEqual(fleet.notice, "Mac 1 now shows a card asking for Microphone.")
        XCTAssertEqual(LabCommand.askPermission(.microphone).request(id: "a").permission, "mic")
        XCTAssertEqual(LabCommand.askPermission(.inputMonitoring).request(id: "a").permission, "input")
        let events = try await stopAndLoad()
        let asked = try XCTUnwrap(events.first { $0.kind == .permissionAsked })
        XCTAssertEqual(asked.payload.detail, "mic")
        XCTAssertEqual(asked.payload.status, "card")
    }

    func testWhichPermissionARefusedCommandLacked() {
        let missing: [SetupPermission] = [.camera, .accessibility]
        XCTAssertEqual(LabAskRules.permission(refusing: .typeText("a"), code: "permission", missing: missing), .accessibility)
        XCTAssertNil(LabAskRules.permission(refusing: .lock, code: "permission", missing: missing))
        XCTAssertNil(LabAskRules.permission(refusing: .typeText("a"), code: "failed", missing: missing))
        XCTAssertEqual(LabAskRules.words(.init(requestID: "r", name: "n", ok: true, text: "allowed"), permission: .camera, name: "A"),
                       "Camera is already allowed on A.")
    }
}
