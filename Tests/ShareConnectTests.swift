import XCTest

final class ShareConnectTests: XCTestCase {
    typealias R = ShareConnectRules

    func testTheStepFollowsWhatIsMissing() {
        XCTAssertEqual(R.step(readiness: .ready, signingIn: false), .share)
        XCTAssertEqual(R.step(readiness: .signedOut, signingIn: false), .signIn)
        XCTAssertEqual(R.step(readiness: .signedOut, signingIn: true), .waitingSignIn)
        XCTAssertEqual(R.step(readiness: .needsWorkDrive, signingIn: false), .connect)
        XCTAssertEqual(R.step(readiness: .connecting, signingIn: false), .waitingConnect)
        XCTAssertEqual(R.step(readiness: .notSetUp, signingIn: false), .notSetUp)
    }

    func testTheButtonSaysWhatItDoes() {
        XCTAssertEqual(R.primaryTitle(.signIn, pending: 2), "Sign in to share")
        XCTAssertEqual(R.primaryTitle(.connect, pending: 2), "Connect WorkDrive to share")
        XCTAssertEqual(R.primaryTitle(.share, pending: 2), "Share with 2 people")
    }

    func testOnlyAWaitOrAServerGapSwitchesTheButtonOff() {
        XCTAssertNil(R.stepReason(.signIn)); XCTAssertNil(R.stepReason(.connect)); XCTAssertNil(R.stepReason(.share))
        XCTAssertNotNil(R.stepReason(.waitingSignIn)); XCTAssertNotNil(R.stepReason(.waitingConnect)); XCTAssertNotNil(R.stepReason(.notSetUp))
    }

    func testAWaitingShareGoesAheadOnlyWhenReady() {
        XCTAssertTrue(R.shouldResume(waiting: true, readiness: .ready))
        XCTAssertFalse(R.shouldResume(waiting: true, readiness: .needsWorkDrive))
        XCTAssertFalse(R.shouldResume(waiting: false, readiness: .ready))
    }

    func testUploadFirstWords() {
        XCTAssertEqual(R.uploadHeadline(inCloud: false, sharing: true), "Uploading to the cloud first")
        XCTAssertEqual(R.uploadHeadline(inCloud: true, sharing: true), "Updating the cloud copy")
    }

    func testAConnectionThatRanOutIsAskedForNotShownAsAnError() {
        XCTAssertTrue(R.interruptedByConnection(.reconnect)); XCTAssertTrue(R.interruptedByConnection(.signedOut))
        XCTAssertTrue(R.interruptedByConnection(.notConnected))
        XCTAssertFalse(R.interruptedByConnection(.noNetwork)); XCTAssertFalse(R.interruptedByConnection(.storageFull(organization: true)))
    }

    func testDeliveryLines() {
        func line(_ m: InviteDelivery.Mail, via: String? = nil, blocked: Bool = false, on: Bool = false) -> R.DeliveryLine {
            R.deliveryLine(InviteDelivery(email: "a@x.org", mail: m, via: via), mailBlocked: blocked, mailOn: on)
        }
        XCTAssertEqual(line(.sent), R.DeliveryLine(text: "Sent", tone: .ok, action: nil))
        let fb = line(.sentFallback, via: "noreply@greenroom.app")
        XCTAssertEqual(fb.text, "Sent from noreply@greenroom.app"); XCTAssertEqual(fb.action, .allowMail); XCTAssertEqual(fb.actionTitle, "Connect WorkDrive")
        XCTAssertNil(line(.sentFallback, on: true).action, "Mail is allowed: it is being sent again")
        let blocked = line(.sentFallback, via: "noreply@greenroom.app", blocked: true)
        XCTAssertNil(blocked.action, "no Allow button that would only loop"); XCTAssertTrue(blocked.text.contains("doesn\u{2019}t allow"))
        XCTAssertEqual(line(.failed).action, .copyLink); XCTAssertEqual(line(.failed).tone, .bad)
        XCTAssertEqual(line(.notSetUp).action, .copyLink); XCTAssertEqual(line(.notSetUp).actionTitle, "Copy link")
    }

    func testWhoIsSentAgainAfterAllowZohoMail() {
        let d = ["a@x.org": InviteDelivery(email: "a@x.org", mail: .sentFallback, via: nil),
                 "b@x.org": InviteDelivery(email: "b@x.org", mail: .sent, via: "me@x.org"),
                 "c@x.org": InviteDelivery(email: "c@x.org", mail: .failed, via: nil),
                 "d@x.org": InviteDelivery(email: "d@x.org", mail: .notSetUp, via: nil)]
        XCTAssertEqual(R.fallbackResend(d, order: ["a@x.org", "b@x.org", "c@x.org", "d@x.org", "e@x.org"],
                                        listed: ["a@x.org", "b@x.org", "c@x.org", "d@x.org", "e@x.org"]), ["a@x.org", "c@x.org", "d@x.org"])
        // Somebody the service no longer lists is never sent to (that would add them back).
        XCTAssertEqual(R.fallbackResend(d, order: ["a@x.org", "c@x.org"], listed: ["c@x.org"]), ["c@x.org"])
    }

    func testDecodeTheShareAnswer() {
        let ok = Data(#"{"ok":true,"delivery":{"email":"a@x.org","mail":"sent_fallback","via":"g@greenroom.app"}}"#.utf8)
        XCTAssertEqual(R.decodeDelivery(ok), InviteDelivery(email: "a@x.org", mail: .sentFallback, via: "g@greenroom.app"))
        XCTAssertEqual(R.decodeDelivery(Data(#"{"delivery":{"email":"a@x.org","mail":"not_set_up"}}"#.utf8))?.mail, .notSetUp)
        XCTAssertNil(R.decodeDelivery(Data(#"{"ok":true}"#.utf8)), "an older service, or someone who already had access")
        XCTAssertNil(R.decodeDelivery(Data(#"{"delivery":{"email":"a@x.org","mail":"weird"}}"#.utf8)))
        XCTAssertNil(R.decodeDelivery(Data("nope".utf8)))
    }

    func testEditorLinesMatchTheWeb() {
        XCTAssertEqual(R.editorLine(.needsConnect, name: "Meera"), R.EditorLine(text: "Meera needs to connect WorkDrive. We\u{2019}ll set it up when they do.", action: nil))
        XCTAssertEqual(R.editorLine(.ownerOffline, name: "Meera"), R.EditorLine(text: "Reconnect your WorkDrive to finish giving Meera access.", action: "Reconnect"))
        XCTAssertNil(R.editorLine(.active, name: "Meera")); XCTAssertNil(R.editorLine(.applying, name: "Meera"))
        XCTAssertTrue(R.editorLine(.needsConnect, name: "")!.text.hasPrefix("They needs"), "same words as the web when no name is known")
    }

    func testTheRowCarriesTheLinesAndTheReconnectButton() {
        let rows = ShareModalRules.rows(host: "me@x.org", existing: [("meera@x.org", .editor), ("ravi@x.org", .viewer)], draft: [],
                                        grants: ["meera@x.org": EditGrant(state: .ownerOffline)],
                                        deliveries: ["ravi@x.org": InviteDelivery(email: "ravi@x.org", mail: .sentFallback, via: nil)])
        XCTAssertEqual(rows[1].grantLine, "Reconnect your WorkDrive to finish giving Meera access.")
        XCTAssertEqual(rows[1].grantAction, "Reconnect")
        XCTAssertEqual(rows[2].delivery?.action, .allowMail)
    }

    func testLookingAgain() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(R.refreshDue(last: nil, now: t, activated: false))
        XCTAssertFalse(R.refreshDue(last: t, now: t.addingTimeInterval(29), activated: false))
        XCTAssertTrue(R.refreshDue(last: t, now: t.addingTimeInterval(30), activated: false))
        XCTAssertTrue(R.refreshDue(last: t, now: t.addingTimeInterval(5), activated: true), "coming to the front looks at once")
        XCTAssertFalse(R.refreshDue(last: t, now: t.addingTimeInterval(1), activated: true), "but not twice in a heartbeat")
    }

    func testTheShareBodyAsksForAResendOnlyWhenTold() throws {
        let plain = try JSONSerialization.jsonObject(with: CarrierRules.shareBody(email: "a@x.org", role: .viewer)) as? [String: Any]
        XCTAssertNil(plain?["resend"])
        let again = try JSONSerialization.jsonObject(with: CarrierRules.shareBody(email: "a@x.org", role: .viewer, resend: true)) as? [String: Any]
        XCTAssertEqual(again?["resend"] as? Bool, true)
    }
}
