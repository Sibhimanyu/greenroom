import XCTest

/// Rule 3 of the owner's 2026-12-15 workspace rules: each Greenroom window opens hidden or shown.
final class ShareOpeningTests: XCTestCase {

    private func piece(_ kind: LayoutPiece.Kind, _ value: Bool? = nil) -> LayoutPiece {
        var p = LayoutPiece(kind: kind, rect: .full)
        p.opensHiddenFromShare = value
        return p
    }

    private let kinds: [LayoutPiece.Kind] = [
        .meeting(fillsDisplay: false, startsHidden: false), .chat, .view(.gallery, startsHidden: false), .recordingPanel,
        .app(AppPiece(bundleID: "com.apple.Safari")), .app(AppPiece(bundleID: Visibility.builtInBrowserID)), .roomScreen,
    ]

    // MARK: The saved file

    func testAnOldWorkspaceFileDecodesToTheDefault() throws {
        let old = #"{"id":"6C7B1E4A-9C0E-4E0A-8E55-3C2F8D2D1A11","kind":{"type":"chat"},"rect":{"x":0,"y":0,"w":0.5,"h":1},"showsToEveryone":false}"#
        let decoded = try JSONDecoder().decode(LayoutPiece.self, from: Data(old.utf8))
        XCTAssertNil(decoded.opensHiddenFromShare, "the old showsToEveryone key is not reused")
        XCTAssertFalse(ShareOpening.opensHidden(decoded))
    }

    func testTheChoiceRoundTripsAndNilStaysOutOfTheFile() throws {
        for value in [true, false] {
            let p = piece(.chat, value)
            let back = try JSONDecoder().decode(LayoutPiece.self, from: JSONEncoder().encode(p))
            XCTAssertEqual(back.opensHiddenFromShare, value)
        }
        let json = String(decoding: try JSONEncoder().encode(piece(.chat)), as: UTF8.self)
        XCTAssertFalse(json.contains("opensHiddenFromShare"), json)
    }

    // MARK: Defaults and which kinds offer the control

    func testTheKindsDefault() {
        for kind in kinds {
            XCTAssertEqual(ShareOpening.defaultOpensHidden(kind), kind.isRecordingPanel, "\(kind)")
            XCTAssertEqual(ShareOpening.opensHidden(piece(kind)), kind.isRecordingPanel, "\(kind)")
        }
    }

    func testOnlyGreenroomsOwnWindowsWithAnEyeOfferTheControl() {
        let offered = kinds.filter(ShareOpening.offersControl)
        XCTAssertEqual(offered, [kinds[0], kinds[1], kinds[2], kinds[3]], "Meeting, Chat, a view and the Recording panel; not apps, the Browser or the audience screen")
    }

    func testSettingStoresNothingWhenItEqualsTheDefaultAndNothingForKindsWithoutTheControl() {
        XCTAssertNil(ShareOpening.setting(piece(.chat), opensHidden: false).opensHiddenFromShare)
        XCTAssertEqual(ShareOpening.setting(piece(.chat), opensHidden: true).opensHiddenFromShare, true)
        XCTAssertNil(ShareOpening.setting(piece(.recordingPanel, false), opensHidden: true).opensHiddenFromShare)
        XCTAssertEqual(ShareOpening.setting(piece(.recordingPanel), opensHidden: false).opensHiddenFromShare, false)
        let projector = piece(.roomScreen)
        XCTAssertEqual(ShareOpening.setting(projector, opensHidden: true), projector)
    }

    // MARK: Kind x value x share target

    func testKindByValueByShareTarget() {
        let targets: [Visibility.Target] = [.wholeScreen, .window(bundleID: nil), .whiteboard, .presentation, .justMe]
        for kind in kinds where ShareOpening.offersControl(kind) {
            for value in [nil, true, false] as [Bool?] {
                let p = piece(kind, value)
                let hidden = value ?? ShareOpening.defaultOpensHidden(kind)
                for target in targets {
                    let badge = Visibility.everyoneSees(piece: p, target: target)
                    switch target {
                    case .wholeScreen:
                        XCTAssertEqual(badge.isOn, !hidden, "\(kind) \(String(describing: value)) whole screen")
                        XCTAssertFalse(badge.isFixed, "\(kind): the eye can still be clicked")
                    default:
                        XCTAssertFalse(badge.isOn, "\(kind) \(String(describing: value)) \(target): nothing but the whole screen shows a window")
                    }
                }
            }
        }
    }

    func testTheProjectorAndOtherAppsKeepTheirOwnAnswer() {
        XCTAssertEqual(Visibility.everyoneSees(piece: piece(.roomScreen, true), target: .wholeScreen), .fixedOff(Visibility.roomScreenReason))
        XCTAssertTrue(Visibility.everyoneSees(piece: piece(.app(AppPiece(bundleID: "com.apple.Safari")), true), target: .wholeScreen).isOn)
    }

    // MARK: When the saved value reaches an open window

    func testOnlyStartAndChoosingAWorkspacePushTheSavedValueToOpenWindows() {
        for trigger in PlacementTrigger.allCases {
            XCTAssertEqual(ShareOpening.pushesToOpenWindows(trigger), trigger == .start || trigger == .switchedLayout, "\(trigger)")
        }
    }

    func testALiveEyeClickSurvivesHideShowAndADisplayChange() {
        for trigger in [PlacementTrigger.meetingShown, .displaysConnectedOrDisconnected, .displaySettingsChanged, .windowAppeared, .tick, .layoutEdited] {
            XCTAssertFalse(ShareOpening.pushesToOpenWindows(trigger), "\(trigger)")
        }
    }

    func testSnapBackLeavesTheEyesAlone() {
        XCTAssertFalse(ShareOpening.pushesToOpenWindows(.snapBack))
    }

    func testAWindowReopensWithTheEyeItWasLeftWith() {
        var eyes = ShareOpening.EyeMemory()
        let speaker = ShareOpening.Window.view("activeSpeaker")
        XCTAssertFalse(eyes.opensShown(speaker, saved: false))
        XCTAssertTrue(eyes.opensShown(speaker, saved: true))
        eyes.click(speaker, shown: true)
        XCTAssertTrue(eyes.opensShown(speaker, saved: false))
        XCTAssertFalse(eyes.opensShown(.chat, saved: false), "another window is not affected")
        eyes.click(speaker, shown: false)
        XCTAssertFalse(eyes.opensShown(speaker, saved: true))
        eyes.forget()
        XCTAssertTrue(eyes.opensShown(speaker, saved: true))
    }

    // MARK: Words

    func testTheWordsAreApartFromStartsHiddenOnMyScreen() {
        XCTAssertEqual(ShareOpening.words(opensHidden: false), "Opens shown to everyone")
        XCTAssertEqual(ShareOpening.words(opensHidden: true), "Opens hidden from everyone")
        XCTAssertFalse(ShareOpening.tooltip.isEmpty)
    }

    // MARK: Tile style

    func testAWindowOpeningHiddenDrawsTranslucentAndShownDrawsSolid() {
        XCTAssertEqual(ShareOpening.tileStyle(piece(.recordingPanel)), .translucent, "the panel's default is hidden")
        XCTAssertEqual(ShareOpening.tileStyle(piece(.recordingPanel, false)), .solid)
        XCTAssertEqual(ShareOpening.tileStyle(piece(.chat)), .solid)
        XCTAssertEqual(ShareOpening.tileStyle(piece(.chat, true)), .translucent)
        XCTAssertEqual(ShareOpening.tileStyle(piece(.view(.gallery, startsHidden: false))), .solid)
    }

    func testKindsWithoutTheControlAreAlwaysSolid() {
        for kind in kinds where !ShareOpening.offersControl(kind) {
            XCTAssertEqual(ShareOpening.tileStyle(piece(kind, true)), .solid)
        }
    }

    func testTranslucentIsLessOpaqueButStillLegible() {
        XCTAssertEqual(ShareOpening.tileFillOpacity(.solid), 1)
        XCTAssertLessThan(ShareOpening.tileFillOpacity(.translucent), 1)
        XCTAssertGreaterThan(ShareOpening.tileFillOpacity(.translucent), 0.2)
    }
}
