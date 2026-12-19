import XCTest

final class YouTubeChannelRulesTests: XCTestCase {
    private typealias R = YouTubeChannelRules

    private func ch(_ id: String, _ name: String = "", app: YouTubeGoogleApp = .shared) -> YouTubeConnectedChannel {
        YouTubeConnectedChannel(id: id, name: name.isEmpty ? "Channel \(id)" : name, avatarURL: nil, app: app)
    }

    // MARK: Token keys

    func testEachChannelHasItsOwnTokenKey() {
        XCTAssertEqual(R.tokenKey(channelID: "UC123"), "youtubeRefreshToken.UC123")
        XCTAssertNotEqual(R.tokenKey(channelID: "UC123"), R.tokenKey(channelID: "UC456"))
    }

    func testTheLegacySignInKeepsTheOldPlainKey() {
        XCTAssertEqual(R.tokenKey(channelID: R.legacyID), "youtubeRefreshToken")
        XCTAssertEqual(R.tokenKey(channelID: ""), "youtubeRefreshToken")
    }

    // MARK: channels.list

    private let list = Data("""
    {"items":[
      {"id":"UCabc","snippet":{"title":"Maths","thumbnails":{"default":{"url":"https://x/d.png"},"high":{"url":"https://x/h.png"}}}},
      {"id":"UCdef","snippet":{"title":"Science"}},
      {"snippet":{"title":"No id"}}
    ]}
    """.utf8)

    func testChannelIDsAreParsedFromChannelsList() {
        let all = R.channels(fromChannelsList: list)
        XCTAssertEqual(all.map(\.id), ["UCabc", "UCdef"])
        XCTAssertEqual(all.map(\.name), ["Maths", "Science"])
        XCTAssertEqual(all[0].avatarURL, "https://x/d.png")
        XCTAssertNil(all[1].avatarURL)
    }

    func testTheFirstChannelCarriesItsID() {
        XCTAssertEqual(YouTubeUploadRules.channel(fromChannelsList: list)?.id, "UCabc")
    }

    func testNoItemsMeansNoChannels() {
        XCTAssertEqual(R.channels(fromChannelsList: Data(#"{"items":[]}"#.utf8)), [])
        XCTAssertEqual(R.channels(fromChannelsList: Data("nope".utf8)), [])
    }

    func testAChannelSavedBeforeIDsStillDecodes() throws {
        let old = Data(#"{"name":"Maths","avatarURL":"https://x/a.png"}"#.utf8)
        let decoded = try JSONDecoder().decode(YouTubeChannel.self, from: old)
        XCTAssertEqual(decoded, YouTubeChannel(id: "", name: "Maths", avatarURL: "https://x/a.png"))
        let round = try JSONDecoder().decode(YouTubeChannel.self, from: JSONEncoder().encode(YouTubeChannel(id: "UC1", name: "A", avatarURL: nil)))
        XCTAssertEqual(round.id, "UC1")
    }

    // MARK: The list

    func testAddingANewChannelAppendsAndLeavesTheOthers() {
        let (next, replaced) = R.adding(ch("B"), to: [ch("A")])
        XCTAssertEqual(next.map(\.id), ["A", "B"])
        XCTAssertFalse(replaced)
    }

    func testAddingAConnectedChannelReplacesItInPlace() {
        var renamed = ch("A"); renamed.name = "New name"; renamed.app = .own
        let (next, replaced) = R.adding(renamed, to: [ch("A"), ch("B")])
        XCTAssertEqual(next.map(\.id), ["A", "B"])
        XCTAssertEqual(next[0].name, "New name")
        XCTAssertEqual(next[0].app, .own)
        XCTAssertTrue(replaced)
    }

    func testRemovingOneKeepsTheRest() {
        XCTAssertEqual(R.removing(id: "A", from: [ch("A"), ch("B")]).map(\.id), ["B"])
    }

    func testAChannelWhoseTokenIsGoneIsForgottenAndOnlyThatOne() {
        let kept = R.keeping([ch("A"), ch("B"), ch("C")]) { $0 != "B" }
        XCTAssertEqual(kept.map(\.id), ["A", "C"])
    }

    func testTheChosenAppsChannels() {
        let all = [ch("A"), ch("B", app: .own), ch("C")]
        XCTAssertEqual(R.channels(all, for: .shared).map(\.id), ["A", "C"])
        XCTAssertEqual(R.channels(all, for: .own).map(\.id), ["B"])
    }

    // MARK: The default

    func testTheDefaultIsTheStoredOneElseTheFirst() {
        let l = [ch("A"), ch("B")]
        XCTAssertEqual(R.defaultChannel(in: l, defaultID: "B")?.id, "B")
        XCTAssertEqual(R.defaultChannel(in: l, defaultID: "")?.id, "A")
        XCTAssertEqual(R.defaultChannel(in: l, defaultID: "gone")?.id, "A")
        XCTAssertNil(R.defaultChannel(in: [], defaultID: "A"))
    }

    func testTheDefaultSurvivesChangesUntilItsChannelIsRemoved() {
        XCTAssertEqual(R.defaultID(afterChangeTo: [ch("A"), ch("B")], current: "B"), "B")
        XCTAssertEqual(R.defaultID(afterChangeTo: [ch("A")], current: "B"), "A")
        XCTAssertEqual(R.defaultID(afterChangeTo: [], current: "B"), "")
        XCTAssertEqual(R.defaultID(afterChangeTo: [ch("A")], current: ""), "A")
    }

    func testARecordFromBeforeChannelsUsesTheDefault() {
        let l = [ch("A"), ch("B")]
        XCTAssertEqual(R.resolved(requested: nil, in: l, defaultID: "B")?.id, "B")
        XCTAssertEqual(R.resolved(requested: "", in: l, defaultID: "B")?.id, "B")
        XCTAssertEqual(R.resolved(requested: "A", in: l, defaultID: "B")?.id, "A")
        XCTAssertEqual(R.resolved(requested: "removed", in: l, defaultID: "B")?.id, "B")
        XCTAssertNil(R.resolved(requested: "A", in: [], defaultID: ""))
    }

    func testTheSheetStartsOnTheDefault() {
        XCTAssertEqual(R.initialSelection([ch("A"), ch("B")], defaultID: "B"), "B")
        XCTAssertNil(R.initialSelection([], defaultID: "B"))
    }

    // MARK: Settings words

    func testRowsTagTheDefaultAndOfferTheRightButtons() {
        let rows = R.rows([ch("A", "Maths"), ch("B", "Science")], defaultID: "A")
        XCTAssertEqual(rows.map(\.name), ["Maths", "Science"])
        XCTAssertEqual(rows.map(\.isDefault), [true, false])
        XCTAssertEqual(rows[0].actions, [.remove])
        XCTAssertEqual(rows[1].actions, [.makeDefault, .remove])
    }

    func testOneChannelHasNoDefaultTagAndOnlyRemove() {
        let rows = R.rows([ch("A", "Maths")], defaultID: "A")
        XCTAssertEqual(rows.count, 1)
        XCTAssertFalse(rows[0].isDefault)
        XCTAssertEqual(rows[0].actions, [.remove])
    }

    func testANamelessChannelHasAPlainName() {
        var c = ch("A"); c.name = "  "
        XCTAssertEqual(R.displayName(c), "YouTube channel")
    }

    func testTheWords() {
        XCTAssertEqual(R.title(.makeDefault), "Make default")
        XCTAssertEqual(R.title(.remove), "Remove")
        XCTAssertEqual(R.defaultTag, "Default")
        XCTAssertEqual(R.addButtonTitle, "Add a channel")
        XCTAssertEqual(R.summary(count: 1), "1 channel connected")
        XCTAssertEqual(R.summary(count: 3), "3 channels connected")
        XCTAssertTrue(R.addHint.contains("only added to in YouTube Studio"))
        XCTAssertTrue(R.addHint.contains("manager of the brand account"))
    }

    func testTheAccountLineCountsChannels() {
        var facts = YouTubeAccountFacts(
            route: YouTubeRouteFacts(prefersOwnApp: false, sharedClientID: "real.apps.googleusercontent.com", ownClientID: "", ownClientSecret: ""),
            signedIn: true, tokenApp: .shared, channelName: "Maths", signingIn: false)
        XCTAssertEqual(YouTubeAccountRules.choice(facts).account, "Signed in as Maths")
        facts.channelCount = 2
        XCTAssertEqual(YouTubeAccountRules.choice(facts).account, "2 channels connected")
    }

    // MARK: The picker

    func testThePickerListsEachChannelThenAddAChannel() {
        let items = R.pickerItems([ch("A", "Maths"), ch("B", "Science")])
        XCTAssertEqual(items.map(\.title), ["Maths", "Science", "Add a channel\u{2026}"])
        XCTAssertEqual(items.map(\.kind), [.channel(id: "A"), .channel(id: "B"), .addChannel])
        XCTAssertEqual(Set(items.map(\.id)).count, 3)
    }

    func testThePickerAlwaysEndsWithAddAChannel() {
        XCTAssertEqual(R.pickerItems([]).map(\.kind), [.addChannel])
    }

    // MARK: The move from one sign-in to many

    private let maths = YouTubeChannel(id: "UCm", name: "Maths", avatarURL: nil)

    func testNothingStoredMeansNothingToMove() {
        XCTAssertEqual(R.migration(legacyTokenPresent: false, list: [], readChannel: maths), .nothing)
    }

    func testAKnownChannelMovesTheToken() {
        XCTAssertEqual(R.migration(legacyTokenPresent: true, list: [ch(R.legacyID)], readChannel: maths), .moveTo(maths))
    }

    func testAnUnreadableChannelKeepsTheTokenAsALegacyEntry() {
        XCTAssertEqual(R.migration(legacyTokenPresent: true, list: [], readChannel: nil), .keepAsLegacy)
    }

    func testTheLegacyEntryIsNotAddedTwice() {
        XCTAssertEqual(R.migration(legacyTokenPresent: true, list: [ch(R.legacyID)], readChannel: nil), .nothing)
    }

    func testAChannelWithoutAnIDCannotMove() {
        let noID = YouTubeChannel(id: "", name: "Maths", avatarURL: nil)
        XCTAssertEqual(R.migration(legacyTokenPresent: true, list: [], readChannel: noID), .keepAsLegacy)
    }

    // MARK: A refusal names the channel

    func testAForbiddenChannelIsNamedWithWhatToCheck() {
        let p = YouTubeErrorRules.problem(status: 403, reason: "forbidden", message: "", sharedApp: true, channelName: "Maths")
        XCTAssertEqual(p.kind, .channelCantTake)
        XCTAssertTrue(p.title.contains("Maths"))
        XCTAssertTrue(p.detail.contains("own or manage"))
        XCTAssertTrue(p.detail.contains("YouTube Studio"))
        XCTAssertEqual(p.actions, [.addChannel, .openStudio])
    }

    func testEveryRefusalReasonNamesTheChannel() {
        for reason in ["forbidden", "insufficientPermissions", "youtubeSignupRequired", "channelClosed", "channelSuspended"] {
            let p = YouTubeErrorRules.problem(status: 403, reason: reason, message: "", sharedApp: true, channelName: "Maths")
            XCTAssertEqual(p.kind, .channelCantTake, reason)
        }
    }

    func testWithoutAChannelTheOldWordsStay() {
        XCTAssertEqual(YouTubeErrorRules.problem(status: 403, reason: "insufficientPermissions", message: "", sharedApp: true).kind, .needsPermission)
        XCTAssertEqual(YouTubeErrorRules.problem(status: 401, reason: "youtubeSignupRequired", message: "", sharedApp: true).kind, .noChannel)
    }

    func testQuotaIsStillQuotaWhenAChannelIsKnown() {
        let p = YouTubeErrorRules.problem(status: 403, reason: "quotaExceeded", message: "", sharedApp: true, channelName: "Maths")
        XCTAssertEqual(p.kind, .quotaUsedUp)
    }
}
