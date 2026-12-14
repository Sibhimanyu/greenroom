import XCTest

/// DESIGN.md 2026-12-14: one surface for every Meeting side panel, in every host.
final class SidePanelSurfaceRulesTests: XCTestCase {
    private typealias R = SidePanelSurfaceRules

    func testNoHostPaintsAPanelBackground() {
        for host in SidePanelHost.allCases { XCTAssertFalse(R.paintsOwnBackground(in: host), "\(host)") }
    }

    func testEveryHostIsDark() {
        for host in SidePanelHost.allCases { XCTAssertTrue(R.isDark(in: host), "\(host)") }
    }

    // The same window state gives the same backdrop in the column, a popped-out window and the Bar's window.
    func testTheBackdropDependsOnWhoSeesTheWindowNotOnTheHost() {
        for host in SidePanelHost.allCases {
            XCTAssertEqual(R.backdrop(in: host, classSees: false), .frosted, "\(host)")
            XCTAssertEqual(R.backdrop(in: host, classSees: true), .solid, "\(host)")
        }
    }

    func testControlFillsAreTranslucentWhite() {
        XCTAssertLessThanOrEqual(R.controlFillOpacity.upperBound, 0.2)
        XCTAssertGreaterThan(R.controlFillOpacity.lowerBound, 0)
    }

    func testEveryPanelIsHostedSomewhere() {
        XCTAssertEqual(Set(SidePanelHost.allCases).count, 3)
        XCTAssertEqual(MeetingSidePanel.allCases.count, 4)
    }
}
