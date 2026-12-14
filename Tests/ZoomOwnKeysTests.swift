//
//  ZoomOwnKeysTests.swift
//  GreenroomTests
//
//  The pasted-keys value and the REST-source fallback. The Keychain is a
//  closure here; no secret is real.
//
// Spec: studio-recording R-arch (account-meetings refactor, behaviour-preserving)
import XCTest

final class ZoomOwnKeysTests: XCTestCase {
    private func keys(sdkID: String = "", sdkSecret: String = "", acct: String = "", cid: String = "", secret: String = "",
                      loaded: Bool = true, stored: Set<String> = []) -> ZoomOwnKeys {
        ZoomOwnKeys(sdkClientID: sdkID, sdkClientSecret: sdkSecret, s2sAccountID: acct, s2sClientID: cid,
                    s2sClientSecret: secret, secretsLoaded: loaded, storedSecretPresent: { stored.contains($0) })
    }

    func testNothingTypedIsNotStarted() {
        let k = keys()
        XCTAssertFalse(k.sdkStarted); XCTAssertFalse(k.s2sStarted); XCTAssertFalse(k.complete)
    }

    func testBeforeTheLazyLoadAStoredSecretCounts() {
        let k = keys(sdkID: "id", acct: "a", cid: "c", loaded: false,
                     stored: [ZoomOwnKeys.sdkSecretItem, ZoomOwnKeys.s2sSecretItem])
        XCTAssertTrue(k.sdkComplete); XCTAssertTrue(k.s2sComplete); XCTAssertTrue(k.complete)
    }

    func testAfterTheLoadTheFieldDecidesNotTheKeychain() {
        let k = keys(sdkID: "id", sdkSecret: "", loaded: true, stored: [ZoomOwnKeys.sdkSecretItem])
        XCTAssertFalse(k.sdkComplete)
    }

    func testStartedMeansAnyPart() {
        XCTAssertTrue(keys(acct: "a").s2sStarted)
        XCTAssertTrue(keys(secret: "s").s2sStarted)
        XCTAssertTrue(keys(sdkSecret: "s").sdkStarted)
        XCTAssertFalse(keys(acct: "a").s2sComplete)
    }

    // MARK: REST source

    private func facts(signedIn: Bool = false, prefers: Bool = false, s2s: Bool = false, sdk: Bool = false,
                       soon: Bool = false) -> ZoomRouteFacts {
        ZoomRouteFacts(signedIn: signedIn, accountName: "N", accountEmail: "e", endpointSet: true, ownSDKComplete: sdk,
                       ownS2SComplete: s2s, sdkClientID: "sdk", prefersSignIn: prefers, signInComingSoon: soon)
    }
    private func source(_ f: ZoomRouteFacts) -> ZoomCredentialRules.RESTSource {
        ZoomAccountRules.restSource(route: ZoomRouteRules.route(f), facts: f)
    }

    func testAUsableRouteAnswersItself() {
        XCTAssertEqual(source(facts(prefers: false, s2s: true, sdk: true)), .ownApps)
        XCTAssertEqual(source(facts(signedIn: true, prefers: true)), .signedIn)
    }

    func testAHalfSetUpOwnAppsStillListsWhenItsRESTHalfWorks() {
        XCTAssertEqual(source(facts(s2s: true, sdk: false)), .ownApps)
        XCTAssertEqual(source(facts()), .none)
    }

    func testTheChosenSignInNeverFallsBackToOwnApps() {
        XCTAssertEqual(source(facts(signedIn: false, prefers: true, s2s: true, sdk: true)), .none)
    }

    func testComingSoonSignInNeverAnswers() {
        XCTAssertEqual(source(facts(signedIn: true, prefers: true, soon: true)), .none)
        XCTAssertEqual(source(facts(signedIn: true, prefers: true, s2s: true, soon: true)), .ownApps)
    }
}
