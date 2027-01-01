import XCTest

final class RoomsIslandTests: XCTestCase {
    func testPromptKeepsEveryAnswer() throws {
        var prompt = IslandPrompt(title: "Ana asks to record", detail: "Hall talk")
        prompt.uploadTitle = "Allow"
        prompt.alsoTitle = "Allow all"
        prompt.dismissTitle = "Deny"
        prompt.cancelTitle = "Cancel"
        let words = try XCTUnwrap(RoomsIslandWords.from(.prompt(prompt)))
        XCTAssertEqual(words.choices.map(\.label), ["Allow", "Allow all", "Deny", "Cancel"])
        XCTAssertEqual(words.choices.map(\.press), [.upload(prompt.id), .promptAlso(prompt.id), .notNow(prompt.id), .promptCancel(prompt.id)])
    }

    func testFailureAndCountdownCanBeAnswered() {
        let failed = RoomsIslandWords.from(.status(.failed(NotchFailure(message: "No microphone"))))
        XCTAssertEqual(failed?.choices.map(\.press), [.retry, .close])
        XCTAssertEqual(RoomsIslandWords.from(.countdown(.tick(3)))?.choices.map(\.press), [.cancelCountdown])
    }

    func testTheCountDownEndsOnTheOneWord() {
        XCTAssertEqual(RoomsIslandWords.from(.countdown(.go))?.title, "Recording")
        XCTAssertEqual(RoomsIslandWords.from(.countdown(.go))?.style, .go)
    }

    func testWhatTheRoomAlreadySaysIsNotRepeated() {
        XCTAssertNil(RoomsIslandWords.from(.status(.live(recording: true))))
        XCTAssertNil(RoomsIslandWords.from(.none))
    }

    func testTheMenuWithNoRoomOffersRecordingOnlyWhileThereIsATake() {
        XCTAssertEqual(RoomsStatusRules.rows(recording: .idle, updates: false), [.open, .settings, .quit])
        XCTAssertEqual(RoomsStatusRules.rows(recording: .recording, updates: true), [.open, .pause, .stop, .settings, .updates, .quit])
        XCTAssertEqual(RoomsStatusRules.rows(recording: .paused, updates: false), [.open, .resume, .stop, .settings, .quit])
    }

    func testOnlyAToastWithAnActionCanBeOpened() {
        var toast = IslandToast(title: "Saved", kind: .success)
        XCTAssertEqual(RoomsIslandWords.from(.toast(toast))?.choices, [])
        toast.hasAction = true
        XCTAssertEqual(RoomsIslandWords.from(.toast(toast))?.choices.map(\.press), [.open(toast.id)])
    }

    func testOnlyACardWithACloseHasAnX() {
        var card = IslandCard(key: "k", title: "Recording paused", symbol: "pause")
        let bare = RoomsIslandWords.from(.room(card))
        XCTAssertNil(bare?.close)
        card.close = .putAway
        let words = RoomsIslandWords.from(.room(card))
        XCTAssertEqual(words?.close, .room(.close))
    }

    func testAnXHasItsOwnSettleThoughTheButtonsAreTheSame() {
        var steady = IslandSteadyButtons()
        steady.see(IslandCard(key: "a", title: "", symbol: "", close: .putAway), at: 0)
        XCTAssertTrue(steady.takes(at: 1))
        steady.see(IslandCard(key: "b", title: "", symbol: "", close: .putAway), at: 1)
        XCTAssertFalse(steady.takes(at: 1.1))
    }
}
