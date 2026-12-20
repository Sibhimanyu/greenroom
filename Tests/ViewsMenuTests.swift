import XCTest

/// The Views menu: the Meeting window and every view, a checkmark on each open one.
final class ViewsMenuTests: XCTestCase {

    func testListsTheMeetingWindowThenEveryView() {
        let entries = MeetingMenus.views(.init(), toggleMeetingWindow: {}, toggleView: { _ in })
        XCTAssertEqual(entries.flatTitles, ["Meeting window"] + MeetingView.allCases.filter { $0 != .spotlight }.map(\.title))
        XCTAssertEqual(entries.flatTitles.count, 9, "R88.1: Spotlight person is not offered")
    }

    func testCheckmarksFollowWhatIsOpen() {
        let state = MeetingMenus.ViewsMenuState(meetingWindowOpen: true, openViews: [.gallery, .handsUp], viewsAvailable: true)
        let entries = MeetingMenus.views(state, toggleMeetingWindow: {}, toggleView: { _ in })
        let checked = entries.filter(\.checked).map(\.title)
        XCTAssertEqual(Set(checked), ["Meeting window", "Gallery", "Hands up"])
        let none = MeetingMenus.views(.init(), toggleMeetingWindow: {}, toggleView: { _ in })
        XCTAssertTrue(none.filter(\.checked).isEmpty)
    }

    // Spec: studio-recording R97.3
    /// The bar is up exactly while the Meeting window is open but not showing (collapsed, minimised, covered):
    /// its Views menu must not tick "Meeting window" then, and choosing it brings the window up.
    func testMeetingWindowIsTickedOnlyWhileItShows() {
        XCTAssertTrue(MeetingSurfaces.meetingWindowTicked(open: true, showing: true))
        XCTAssertFalse(MeetingSurfaces.meetingWindowTicked(open: true, showing: false))
        XCTAssertFalse(MeetingSurfaces.meetingWindowTicked(open: false, showing: false))
    }

    func testChoosingAnItemTogglesThatWindow() {
        var toggled: [MeetingView] = []
        var meetingToggled = 0
        let entries = MeetingMenus.views(.init(openViews: [.gallery, .spotlight]),
                                         toggleMeetingWindow: { meetingToggled += 1 },
                                         toggleView: { toggled.append($0) })
        entries.entry(titled: "Gallery")?.action?()
        entries.entry(titled: "Spotlight person")?.action?()
        entries.entry(titled: "Meeting window")?.action?()
        XCTAssertEqual(toggled, [.gallery, .spotlight])
        XCTAssertEqual(meetingToggled, 1)
    }

    func testViewsOffOffersOnlyTheMeetingWindow() {
        let entries = MeetingMenus.views(.init(viewsAvailable: false), toggleMeetingWindow: {}, toggleView: { _ in })
        XCTAssertEqual(entries.flatTitles, ["Meeting window"])
    }

    func testTheMoreMenuHoldsTheViewsSubmenu() {
        let views = MeetingMenus.views(.init(openViews: [.people]), toggleMeetingWindow: {}, toggleView: { _ in })
        let more = MeetingMenus.more(overflow: [], facts: .init(), views: views, .init())
        let submenu = more.entry(titled: "Views")
        XCTAssertEqual(submenu?.kind, .submenu)
        XCTAssertEqual(submenu?.children.count, views.count)
        XCTAssertTrue(MeetingMenus.more(overflow: [], facts: .init(), .init()).entry(titled: "Views") == nil)
    }

    // MARK: The bar's Views menu while the Meeting window is away

    private func barViews(pickers: [MenuEntry] = []) -> [MenuEntry] {
        let views = MeetingMenus.views(.init(), toggleMeetingWindow: {}, toggleView: { _ in },
                                       toggleRecording: {}, toggleProjector: {})
        let facts = MeetingMenus.MeetingFacts(number: "82916390348", passcode: "", joinURL: "https://zoom.us/j/1")
        return MeetingMenus.barViews(views, pickers: pickers, facts: facts, .init())
    }

    /// Kinds top to bottom, "-" for a divider, for reading a failure.
    private func shape(_ entries: [MenuEntry]) -> String {
        entries.map { $0.kind == .separator ? "-" : $0.title }.joined(separator: " | ")
    }

    private func assertNoEmptySection(_ entries: [MenuEntry], file: StaticString = #filePath, line: UInt = #line) {
        let kinds = entries.map(\.kind)
        XCTAssertNotEqual(kinds.first, .separator, shape(entries), file: file, line: line)
        XCTAssertNotEqual(kinds.last, .separator, shape(entries), file: file, line: line)
        for (a, b) in zip(kinds, kinds.dropFirst()) where a == .separator {
            XCTAssertNotEqual(b, .separator, "two dividers in a row: \(shape(entries))", file: file, line: line)
        }
    }

    // Spec: studio-recording R88.3 (the owner, 2026-12-14: "I should only get the windows")
    func testTheBarsMenuIsTheWindowsThenMeetingInfoAndTheZoomApp() {
        let entries = barViews()
        assertNoEmptySection(entries)
        XCTAssertEqual(entries.filter { $0.kind != .separator }.map(\.title),
                       ["Meeting window"] + MeetingView.allCases.filter { $0 != .spotlight }.map(\.title)
                       + ["Recording", "Audience screen", "Meeting info", "Open this meeting in the Zoom app\u{2026}"])
        for gone in ["Microphone and speaker", "Camera", "Raise hand and react", "Security", "Sharing", "Spotlight person"] {
            XCTAssertNil(entries.entry(titled: gone), gone)
        }
    }

    func testAContentViewsPickerSitsWithTheWindows() {
        let picker = MenuEntry.submenu("Whose screen", [.item("Ana") {}])
        let entries = barViews(pickers: [picker])
        assertNoEmptySection(entries)
        let at = entries.firstIndex { $0.title == "Whose screen" }!
        XCTAssertEqual(entries[at - 1].kind, .separator)
        XCTAssertEqual(entries[at - 2].title, "Audience screen")
        XCTAssertEqual(entries[at + 2].title, "Meeting info")
    }

    // Spec: studio-recording R88.2
    func testGreenroomsOwnWindowsFollowWhatIsOpen() {
        var ran: [String] = []
        let closed = MeetingMenus.views(.init(), toggleMeetingWindow: {}, toggleView: { _ in },
                                        toggleRecording: { ran.append("rec") }, toggleProjector: { ran.append("proj") })
        XCTAssertEqual(closed.entry(titled: "Audience screen")?.enabled, false, "no second display")
        XCTAssertEqual(closed.entry(titled: "Audience screen")?.note, MeetingMenus.projectorNeeds)
        closed.entry(titled: "Recording")?.action?()
        XCTAssertEqual(ran, ["rec"])
        let open = MeetingMenus.views(.init(recordingOpen: true, projectorOpen: true), toggleMeetingWindow: {}, toggleView: { _ in },
                                      toggleRecording: {}, toggleProjector: {})
        XCTAssertEqual(open.entry(titled: "Recording")?.checked, true)
        XCTAssertEqual(open.entry(titled: "Audience screen")?.checked, true)
        XCTAssertEqual(open.entry(titled: "Audience screen")?.enabled, true, "open: it can always be closed")
        let plain = MeetingMenus.views(.init(), toggleMeetingWindow: {}, toggleView: { _ in })
        XCTAssertNil(plain.entry(titled: "Recording"), "a caller that cannot open them does not offer them")
    }
}

/// R94: the Meeting window's View menu carries the same windows.
final class WindowsSubmenuTests: XCTestCase {
    func testTheMeetingWindowsViewMenuOffersTheSameWindowsButItself() {
        let views = MeetingMenus.views(.init(), toggleMeetingWindow: {}, toggleView: { _ in },
                                       toggleRecording: {}, toggleProjector: {})
        let windows = MeetingMenus.windowsSubmenu(views)
        XCTAssertEqual(windows?.title, "Windows")
        XCTAssertEqual(windows?.kind, .submenu)
        XCTAssertEqual(windows?.children.filter { $0.kind != .separator }.map(\.title),
                       MeetingView.allCases.filter { $0 != .spotlight }.map(\.title) + ["Recording", "Audience screen"])
        XCTAssertNotEqual(windows?.children.first?.kind, .separator)
    }

    func testNothingToOfferIsNoSubmenu() {
        let only = MeetingMenus.views(.init(viewsAvailable: false), toggleMeetingWindow: {}, toggleView: { _ in })
        XCTAssertNil(MeetingMenus.windowsSubmenu(only))
    }
}

/// The menu builder's divider rule (`[MenuEntry].tidiedSeparators`), for every menu it draws.
final class MenuSeparatorRuleTests: XCTestCase {
    private let a = MenuEntry.item("A") {}
    private let b = MenuEntry.item("B") {}
    private let sep = MenuEntry.separator

    private func shape(_ entries: [MenuEntry]) -> [String] {
        entries.map { $0.kind == .separator ? "-" : $0.title }
    }

    func testRepeatedDividersCollapseToOne() {
        XCTAssertEqual(shape([a, sep, sep, sep, b].tidiedSeparators), ["A", "-", "B"])
    }

    func testLeadingAndTrailingDividersGo() {
        XCTAssertEqual(shape([sep, sep, a, sep, b, sep].tidiedSeparators), ["A", "-", "B"])
        XCTAssertEqual(shape([sep, sep].tidiedSeparators), [])
        XCTAssertEqual(shape([MenuEntry]().tidiedSeparators), [])
    }

    func testAWellFormedMenuIsUnchanged() {
        let header = MenuEntry.header("Camera")
        let entries = [header, a, sep, b]
        XCTAssertEqual(shape(entries.tidiedSeparators), shape(entries))
    }

    func testSubmenusFollowTheSameRule() {
        let sub = MenuEntry.submenu("More", [sep, a, sep, sep, b, sep])
        let tidied = [sub].tidiedSeparators
        XCTAssertEqual(shape(tidied.first!.children), ["A", "-", "B"])
    }

    func testItemsKeepTheirActions() {
        var ran = 0
        let entries = [sep, MenuEntry.item("Go") { ran += 1 }, sep].tidiedSeparators
        entries.first?.action?()
        XCTAssertEqual(ran, 1)
    }
}

