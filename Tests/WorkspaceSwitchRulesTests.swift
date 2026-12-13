import XCTest

// Spec: studio-recording R26 (the "Arrange my windows" switch)
final class WorkspaceSwitchRulesTests: XCTestCase {
    private func library(real: Int, active: Int? = nil) -> (LayoutLibrary, [UUID]) {
        var lib = LayoutLibrary(templates: [LayoutLibrary.starters().first { $0.starter == LayoutLibrary.leaveAlone }!])
        var ids: [UUID] = []
        for i in 0..<real {
            let t = LayoutTemplate(name: "W\(i)")
            lib.templates.append(t)
            ids.append(t.id)
        }
        lib.select(active.map { ids[$0] })
        lib.lastRealID = nil
        return (lib, ids)
    }

    // Spec: studio-recording R26.1
    func testOffIsLeaveMyWindowsAloneActive() {
        let (lib, _) = library(real: 2)
        XCTAssertFalse(WorkspaceSwitchRules.isOn(lib))
        let (on, _) = library(real: 2, active: 1)
        XCTAssertTrue(WorkspaceSwitchRules.isOn(on))
    }

    // Spec: studio-recording R26.1: Leave my windows alone is never a tile.
    func testLeaveMyWindowsAloneIsNotPickable() {
        let (lib, ids) = library(real: 2)
        XCTAssertEqual(WorkspaceSwitchRules.pickable(lib).map(\.id), ids)
    }

    // Spec: studio-recording R26.2: turning off remembers the workspace; turning on restores it.
    func testOffThenOnRestoresTheLastWorkspace() {
        let (lib, ids) = library(real: 3, active: 2)
        let off = WorkspaceSwitchRules.turnedOff(lib)
        XCTAssertFalse(WorkspaceSwitchRules.isOn(off))
        XCTAssertEqual(off.lastRealID, ids[2])
        XCTAssertEqual(WorkspaceSwitchRules.turnedOn(off)?.activeID, ids[2])
    }

    // Spec: studio-recording R26.2: picking a workspace remembers it, so a later off and on returns to it.
    func testSelectRemembersTheWorkspace() {
        var (lib, ids) = library(real: 3)
        lib.select(ids[1])
        XCTAssertEqual(lib.lastRealID, ids[1])
        lib.select(nil)
        XCTAssertEqual(lib.lastRealID, ids[1], "choosing Off keeps what was remembered")
    }

    // Spec: studio-recording R26.2: with nothing remembered, the first saved workspace.
    func testNothingRememberedTakesTheFirst() {
        let (lib, ids) = library(real: 2)
        XCTAssertEqual(WorkspaceSwitchRules.turnOn(lib), .select(ids[0]))
    }

    // Spec: studio-recording R26.3: the remembered one was deleted, so the first saved.
    func testDeletedRememberedFallsBackToTheFirst() {
        var (lib, ids) = library(real: 3, active: 2)
        lib = WorkspaceSwitchRules.turnedOff(lib)
        lib.delete(ids[2])
        XCTAssertNil(lib.lastRealID)
        XCTAssertEqual(WorkspaceSwitchRules.turnOn(lib), .select(ids[0]))
        // A stale id left in the saved value (not through delete) is checked too.
        lib.lastRealID = ids[2]
        XCTAssertEqual(WorkspaceSwitchRules.turnOn(lib), .select(ids[0]))
    }

    // Spec: studio-recording R26.3: no saved workspaces: the editor opens, the switch stays off.
    func testNoWorkspacesOpensTheEditor() {
        let (lib, _) = library(real: 0)
        XCTAssertEqual(WorkspaceSwitchRules.turnOn(lib), .openEditor)
        XCTAssertNil(WorkspaceSwitchRules.turnedOn(lib))
        XCTAssertFalse(WorkspaceSwitchRules.isOn(lib))
    }

    // Spec: studio-recording R26.3: Leave my windows alone is never remembered as a workspace.
    func testLastRealIsNeverLeaveAlone() {
        var (lib, _) = library(real: 1)
        lib.lastRealID = lib.leaveAloneID
        XCTAssertEqual(WorkspaceSwitchRules.turnOn(lib), .select(lib.templates[1].id))
        let data = try! JSONEncoder().encode(lib)
        XCTAssertNil(try! JSONDecoder().decode(LayoutLibrary.self, from: data).lastRealID)
    }

    // Spec: studio-recording R26.2: the remembered workspace is saved with the library.
    func testRememberedWorkspaceSurvivesSaving() throws {
        let (lib, ids) = library(real: 2, active: 1)
        let off = WorkspaceSwitchRules.turnedOff(lib)
        let back = try JSONDecoder().decode(LayoutLibrary.self, from: JSONEncoder().encode(off))
        XCTAssertEqual(back.lastRealID, ids[1])
        XCTAssertFalse(WorkspaceSwitchRules.isOn(back))
    }

    // Spec: studio-recording R26.2, R23.7: a launch starts off but still remembers the workspace that was active.
    func testLaunchRemembersTheActiveWorkspace() {
        let (lib, ids) = library(real: 2, active: 1)
        let out = LaunchDefaults.applying(to: lib, cameraAvailable: true)
        XCTAssertFalse(WorkspaceSwitchRules.isOn(out))
        XCTAssertEqual(out.lastRealID, ids[1])
        XCTAssertEqual(WorkspaceSwitchRules.turnedOn(out)?.activeID, ids[1])
    }

    // Spec: studio-recording R26.1: the dock tile.
    func testDockTile() {
        XCTAssertEqual(WorkspaceSwitchRules.dockValue(name: "Raj San Mode", on: false), "Off")
        XCTAssertEqual(WorkspaceSwitchRules.dockValue(name: "Raj San Mode", on: true), "Raj San Mode")
        XCTAssertEqual(WorkspaceSwitchRules.dockSymbol(on: false), "rectangle.split.2x1.slash")
        XCTAssertEqual(WorkspaceSwitchRules.dockSymbol(on: true), "rectangle.split.2x1")
    }

    // Spec: studio-recording R26.4, R46.1, R46.2: sections. No switch row; the tiles are always there.
    func testSections() {
        typealias R = WorkspaceSwitchRules
        XCTAssertEqual(R.sections(on: false, locked: false, activePieceCount: 0, hasApps: false), [.workspaces, .offCaption])
        XCTAssertEqual(R.sections(on: false, locked: true, activePieceCount: 3, hasApps: true), [.workspaces, .locked])
        XCTAssertEqual(R.sections(on: true, locked: false, activePieceCount: nil, hasApps: false), [.workspaces])
        XCTAssertEqual(R.sections(on: true, locked: true, activePieceCount: 3, hasApps: false), [.workspaces, .locked, .actions])
        XCTAssertEqual(R.sections(on: true, locked: false, activePieceCount: 0, hasApps: true), [.workspaces, .actions])
        XCTAssertFalse(R.tilesEnabled(locked: true))
        XCTAssertTrue(R.tilesEnabled(locked: false))
    }

    // Spec: studio-recording R46.1: a tile taps to select; the selected one taps to turn off.
    func testTapSelectsAndTheSelectedTileTurnsOff() {
        typealias R = WorkspaceSwitchRules
        let a = UUID(), b = UUID()
        XCTAssertEqual(R.tapped(a, on: false, activeID: nil, locked: false), .select(a), "off: a tap turns on with that one")
        XCTAssertEqual(R.tapped(b, on: true, activeID: a, locked: false), .select(b))
        XCTAssertEqual(R.tapped(a, on: true, activeID: a, locked: false), .turnOff)
        // R46.5: a running meeting keeps its workspace, so nothing can be selected or deselected.
        XCTAssertEqual(R.tapped(a, on: true, activeID: a, locked: true), .nothing)
        XCTAssertEqual(R.tapped(b, on: false, activeID: nil, locked: true), .nothing)
        // An id that is active but the switch reads off (Leave my windows alone) is a select, not a turn off.
        XCTAssertEqual(R.tapped(a, on: false, activeID: a, locked: false), .select(a))
    }

    // Spec: studio-recording R46.3: a tap that turns off remembers the workspace, so Settings' switch and the next pick find it.
    func testTurnOffByTapRemembers() {
        let (lib, ids) = library(real: 2, active: 0)
        let off = WorkspaceSwitchRules.turnedOff(lib)
        XCTAssertFalse(WorkspaceSwitchRules.isOn(off))
        XCTAssertEqual(off.lastRealID, ids[0])
        XCTAssertEqual(WorkspaceSwitchRules.turnOn(off), .select(ids[0]), "turning on later (Settings) restores it")
    }

    // Spec: studio-recording R46.2: what off says, what the selected tile says, and the header value.
    func testOffWords() {
        typealias R = WorkspaceSwitchRules
        XCTAssertEqual(R.offCaption(hasWorkspaces: true), "Greenroom won't move any windows. Pick a workspace to use one.")
        XCTAssertEqual(R.offCaption(hasWorkspaces: false), "Greenroom won't move any windows. Edit workspaces to make one.")
        XCTAssertEqual(R.tileHelp(name: "Room", selected: true), "Room. Click again to turn off")
        XCTAssertEqual(R.tileHelp(name: "Room", selected: false), "Room")
        XCTAssertEqual(R.dockValue(name: "", on: false), "Off")
    }

    // Spec: studio-recording R26.7: Settings' switch turns on like Home's, but with none saved it makes one.
    func testSettingsSwitchOnRestoresOrMakesAWorkspace() {
        let (off, ids) = library(real: 2)
        var remembered = off
        remembered.lastRealID = ids[1]
        XCTAssertEqual(WorkspaceSwitchRules.turnedOnOrNew(remembered).activeID, ids[1])
        let (empty, _) = library(real: 0)
        let made = WorkspaceSwitchRules.turnedOnOrNew(empty)
        XCTAssertTrue(WorkspaceSwitchRules.isOn(made))
        XCTAssertEqual(WorkspaceSwitchRules.pickable(made).count, 1)
    }

    // Spec: studio-recording R26.7: picking a card while off turns the switch on; deleting the selected one turns it off.
    func testPickingTurnsOnAndDeletingTheSelectedTurnsOff() {
        let (off, ids) = library(real: 2)
        var lib = off
        lib.select(ids[0])
        XCTAssertTrue(WorkspaceSwitchRules.isOn(lib))
        lib.delete(ids[0])
        XCTAssertFalse(WorkspaceSwitchRules.isOn(lib))
        XCTAssertNil(lib.lastRealID)
    }

    // Spec: studio-recording R26.7: the strip stays, the editor and its caption follow the switch; a meeting disables it.
    func testSettingsLayoutFollowsTheSwitch() {
        typealias R = WorkspaceSwitchRules
        XCTAssertEqual(R.offCaption, "Off: Greenroom won't move any windows at start.")
        XCTAssertTrue(R.showsEditor(on: true))
        XCTAssertFalse(R.showsEditor(on: false))
        XCTAssertEqual(R.settingsSwitchNote(locked: true), LayoutPanelRules.lockedNote)
        XCTAssertNil(R.settingsSwitchNote(locked: false))
    }
}
