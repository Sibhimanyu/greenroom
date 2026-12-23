import XCTest

final class LabPlatformCopyTests: XCTestCase {
    private let off = HelperPermissions(screen: false, camera: false, mic: true, accessibility: false, input: false)

    func testMacReadsAsBefore() {
        XCTAssertEqual(LabPlatformCopy.permissions(.mac), SetupPermission.allCases)
        XCTAssertEqual(LabPlatformCopy.hostNotice(off, .mac), SetupRules.hostNotice(off))
        XCTAssertEqual(LabPlatformCopy.needs([.screen, .accessibility], .mac), "Needs Screen Recording and Accessibility")
        XCTAssertEqual(LabPlatformCopy.off(.screen, .mac), "Screen Recording is off")
        XCTAssertEqual(LabPlatformCopy.refused(.camera, .mac, machine: "Lab-01"), "Camera is off on Lab-01.")
        XCTAssertEqual(LabPlatformCopy.soundLane(.mac), "Mac sound")
        XCTAssertEqual(LabPlatformCopy.soundToggle(.mac), "Sound from their Mac")
        XCTAssertEqual(LabPlatformCopy.typeTheCode(.mac), "Type the 6-digit code shown on that Mac.")
        XCTAssertNil(LabPlatformCopy.controlHint(.mac))
        XCTAssertEqual(LabSendKey.keys(for: .mac), [.appSwitcher, .spotlight, .forceQuit, .missionControl, .lockScreen, .screenshot, .screenshotSelection])
        XCTAssertFalse(LabPlatformCopy.hides(.doNotDisturb(true), .mac, []), "a Mac keeps the item, faded with the reason")
        let preset = LabPreset(dnd: true, hideDesktopIcons: true)
        XCTAssertEqual(LabPlatformCopy.adapted(.prepare(preset), .mac, []), .prepare(preset))
        XCTAssertEqual(LabAgentWords.sourceLost(device: "screen", reason: "denied", name: "Lab-01"),
                       "Screen Recording is off for the Greenroom Lab helper on Lab-01. Allow it in System Settings, Privacy & Security.")
    }

    func testWindowsHasOnlyCameraAndMicrophone() {
        XCTAssertEqual(LabPlatformCopy.missing(off, .windows), [.camera])
        XCTAssertEqual(LabPlatformCopy.hostNotice(off, .windows), "Camera is blocked in Windows privacy settings")
        XCTAssertEqual(LabPlatformCopy.needs([.camera, .microphone], .windows), "Camera and microphone are blocked in Windows privacy settings")
        XCTAssertNil(LabPlatformCopy.hostNotice(HelperPermissions(screen: false, camera: true, mic: true, accessibility: false, input: false), .windows))
        for text in [LabPlatformCopy.hostNotice(off, .windows)!, LabAgentWords.sourceLost(device: "screen", reason: "denied", name: "Lab-02", family: .windows),
                     LabAgentWords.sourceLost(device: "sound", reason: "denied", name: "Lab-02", family: .windows),
                     LabAgentWords.sourceLost(device: "input", reason: "denied", name: "Lab-02", family: .windows),
                     LabAgentWords.controlDenied(reason: "accessibility_not_granted", name: "Lab-02", family: .windows)] {
            for word in ["Screen Recording", "Accessibility", "Input Monitoring", "System Settings", "Mac"] {
                XCTAssertFalse(text.contains(word), text)
            }
        }
    }

    func testWindowsWords() {
        XCTAssertEqual(LabPlatformCopy.noun(.windows), "PC")
        XCTAssertEqual(LabPlatformCopy.soundLane(.windows), "PC sound")
        XCTAssertEqual(LabPlatformCopy.soundToggle(.windows), "Sound from their PC")
        XCTAssertEqual(LabPlatformCopy.controlHint(.windows), "\u{2318} works as Ctrl on this PC")
        XCTAssertEqual(LabAskRules.words(CommandOutcome(requestID: "r", name: "permissions.ask", ok: true, text: "prompted"),
                                         permission: .camera, name: "Lab-02", family: .windows), "Windows is asking for Camera on Lab-02.")
    }

    func testWindowsSendsItsOwnKeys() {
        let keys = LabSendKey.keys(for: .windows)
        XCTAssertFalse(keys.contains(.spotlight))
        for key in keys { XCTAssertFalse(key.stroke.modifiers.contains("command"), key.title) }
    }

    func testWindowsShowsOnlyWhatItAdvertises() {
        let some: LabCapabilities = ["power.lock", "apps.list", "test.prepare"]
        XCTAssertFalse(LabPlatformCopy.hides(.lock, .windows, some))
        XCTAssertTrue(LabPlatformCopy.hides(.doNotDisturb(true), .windows, some))
        XCTAssertTrue(LabPlatformCopy.hides(.nightShift(true), .windows, some))
        XCTAssertFalse(LabPlatformCopy.hides(.doNotDisturb(true), .windows, ["focus.dnd"]))
        XCTAssertTrue(LabPlatformCopy.hides(.doNotDisturb(true), .windows, []), "not connected: no Mac-only item")
        XCTAssertFalse(LabPlatformCopy.hides(.lock, .windows, []), "not connected: the rest stay, faded")
        XCTAssertEqual(LabPlatformCopy.adapted(.prepare(LabPreset(dnd: true, hideDesktopIcons: true)), .windows, some),
                       .prepare(LabPreset(dnd: false, hideDesktopIcons: false)))
        XCTAssertEqual(LabPlatformCopy.adapted(.finish(LabAfterTest(dndOff: true, showDesktopIcons: true)), .windows, some),
                       .finish(LabAfterTest(dndOff: false, showDesktopIcons: false)))
        XCTAssertFalse(LabPlatformCopy.showsPresetLine("dnd", for: [(.windows, some)]))
        XCTAssertFalse(LabPlatformCopy.showsPresetLine("hide_desktop_icons", for: [(.windows, some)]))
        XCTAssertTrue(LabPlatformCopy.showsPresetLine("hide_desktop_icons", for: [(.windows, some), (.mac, [])]))
    }

    func testUnknown() {
        XCTAssertEqual(LabPlatformCopy.noun(.unknown), "computer")
        XCTAssertEqual(LabPlatformCopy.soundLane(.unknown), "Computer sound")
        XCTAssertEqual(LabPlatformCopy.soundToggle(.unknown), "Sound from their computer")
        XCTAssertEqual(LabPlatformCopy.typeTheCode(.unknown), "Type the 6-digit code shown on its screen.")
        XCTAssertEqual(LabPlatformCopy.permissions(.unknown), SetupPermission.allCases)
        XCTAssertEqual(LabPlatformCopy.hostNotice(off, .unknown), SetupRules.hostNotice(off))
        XCTAssertNil(LabPlatformCopy.controlHint(.unknown))
        XCTAssertFalse(LabPlatformCopy.hides(.doNotDisturb(true), .unknown, []))
    }

    func testInstallCommands() {
        XCTAssertEqual(LabInstallSystem.macLinux.command, "curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh")
        XCTAssertEqual(LabInstallSystem.windows.command, "irm https://sibhimanyu.github.io/greenroom/lab/install.ps1 | iex")
    }

    func testASessionRemembersWhatEachMachineRan() throws {
        var device = LabPairedDevice(id: "a", name: "PC", pairedAt: 0)
        device.os = "Windows"
        var draft = LabSessionDraft()
        draft.deviceIDs = ["a"]
        XCTAssertEqual(LabSessionRules.file(for: draft, devices: [device], created: Date()).devices.first?.os, "Windows")
        let old = try JSONDecoder().decode(LabSessionDevice.self, from: Data(#"{"id":"a","name":"Mac"}"#.utf8))
        XCTAssertNil(old.os)
    }
}
