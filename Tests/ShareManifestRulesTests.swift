import XCTest

final class ShareManifestRulesTests: XCTestCase {
    private let all = ShareOptions(includeChat: true, includeQuestions: true)

    func testWhatGoesAndWhatDoesNot() {
        let inc = { (p: String, o: ShareOptions) in ShareIncludeRules.decide(p, options: o) == .include }
        XCTAssertTrue(inc("2026-12-01 10-00-00.mp4", all))
        XCTAssertTrue(inc("2026-12-01 10-00-00.edit.json", all))
        XCTAssertTrue(inc("2026-12-01 10-00-00.versions/abc.version.json", all))
        XCTAssertTrue(inc("2026-12-01 10-00-00 layers/screen.mp4", all))
        XCTAssertTrue(inc("2026-12-01 10-00-00 layers/mask.mp4", all))
        XCTAssertTrue(inc("2026-12-01 10-00-00 voices/Sam.m4a", all))
        XCTAssertTrue(inc("session.json", all))
        XCTAssertTrue(inc("analysis-transcript.txt", all))
        XCTAssertTrue(inc("notes.jsonl", all))
        XCTAssertFalse(inc("frames/f1.jpg", all))
        XCTAssertFalse(inc("audio-for-transcription.wav", all))
        XCTAssertFalse(inc("Replay 10-00.mp4", all))
        XCTAssertFalse(inc("Clip 10-05 (30s).mp4", all))
        XCTAssertFalse(inc("take.chat.jsonl", ShareOptions(includeChat: true, includeQuestions: true)))
        XCTAssertFalse(inc("2026-12-01 10-00-00 layers/layers.jsonl", all))
        XCTAssertFalse(inc("take-in-progress.json", all))
        XCTAssertFalse(inc("pending-clips.json", all))
        XCTAssertFalse(inc(".DS_Store", all))
        XCTAssertFalse(inc("x/.hidden/y.mp4", all))
        XCTAssertFalse(inc("a.mp4.part", all))
        XCTAssertFalse(inc("greenroom-share.json", all))
        XCTAssertFalse(inc(".greenroom-shared.json", all))
    }

    func testChatAndQuestionsFollowTheirChoices() {
        let off = ShareOptions(includeChat: false, includeQuestions: false)
        XCTAssertEqual(ShareIncludeRules.decide("t.chat.json", options: off), .skip("chat"))
        XCTAssertEqual(ShareIncludeRules.decide("t.chat.txt", options: off), .skip("chat"))
        XCTAssertEqual(ShareIncludeRules.decide("t.questions.json", options: off), .skip("questions"))
        XCTAssertEqual(ShareIncludeRules.decide("t.chat.json", options: ShareOptions(includeChat: true, includeQuestions: false)), .include)
        XCTAssertEqual(ShareIncludeRules.decide("t.questions.json", options: ShareOptions(includeChat: false, includeQuestions: true)), .include)
        // The defaults: chat on, audience questions with names off.
        XCTAssertTrue(ShareOptions().includeChat)
        XCTAssertFalse(ShareOptions().includeQuestions)
    }

    func testManifestRoundTripAndTolerance() throws {
        var m = ShareManifest()
        m.greenroomVersion = "1.17.0"; m.title = "Maths 2"; m.sharerName = "Sam"; m.sharerZuid = "100"
        m.created = "2026-12-18T10:00:00Z"; m.updated = "2026-12-18T11:00:00Z"; m.lengthSeconds = 1800
        m.files = [ShareFile(path: "a.mp4", size: 10, hash: "sha256:aa"), ShareFile(path: "b/c.json", size: 5, hash: "sha256:bb")]
        let data = try ShareManifestCoding.encode(m)
        XCTAssertEqual(ShareManifestCoding.decode(data), m)
        XCTAssertEqual(m.totalBytes, 15)
        // Missing keys read as defaults.
        let tolerant = ShareManifestCoding.decode(Data(#"{"title":"T"}"#.utf8))
        XCTAssertEqual(tolerant?.title, "T")
        XCTAssertEqual(tolerant?.files, [])
        // Unknown keys are ignored; a newer format is refused, and recognised as newer.
        XCTAssertNotNil(ShareManifestCoding.decode(Data(#"{"format":1,"future":true}"#.utf8)))
        let newer = Data(#"{"format":99,"title":"T"}"#.utf8)
        XCTAssertNil(ShareManifestCoding.decode(newer))
        XCTAssertTrue(ShareManifestCoding.isNewerFormat(newer))
        XCTAssertNil(ShareManifestCoding.decode(Data("garbage".utf8)))
    }

    func testManifestDates() {
        let d = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ShareManifestCoding.date(ShareManifestCoding.iso(d)), d)
    }

    func testHashRanges() {
        XCTAssertEqual(ShareHash.ranges(size: 0), [])
        XCTAssertEqual(ShareHash.ranges(size: 100), [0..<100])
        let big: Int64 = 100 << 20
        let r = ShareHash.ranges(size: big)
        XCTAssertEqual(r.count, 3)
        XCTAssertEqual(r.first, 0..<(1 << 20))
        XCTAssertEqual(r.last?.upperBound, big)
        XCTAssertTrue(r.allSatisfy { $0.count == 1 << 20 })
    }

    func testHashChangesWithContentAndSize() {
        let a = ShareHash.digest(of: Data("abc".utf8))
        XCTAssertTrue(a.hasPrefix("sha256:"))
        XCTAssertNotEqual(a, ShareHash.digest(of: Data("abd".utf8)))
        let s1 = ShareHash.digest(size: 100 << 20, chunks: [Data([1]), Data([2]), Data([3])])
        let s2 = ShareHash.digest(size: 101 << 20, chunks: [Data([1]), Data([2]), Data([3])])
        XCTAssertTrue(s1.hasPrefix("sample:"))
        XCTAssertNotEqual(s1, s2)
    }

    func testDiffUploadsOnlyNewAndChanged() {
        let a = ShareFile(path: "a.mp4", size: 100, hash: "h1")
        let b = ShareFile(path: "b.edit.json", size: 10, hash: "h2")
        let c = ShareFile(path: "c.version.json", size: 10, hash: "h3")
        let plan = ShareDiffRules.plan(uploaded: [a, b], current: [a, ShareFile(path: "b.edit.json", size: 12, hash: "h2x"), c])
        XCTAssertEqual(plan.unchanged, [a])
        XCTAssertEqual(plan.upload.map(\.path), ["c.version.json", "b.edit.json"])
        XCTAssertTrue(plan.remove.isEmpty)
        XCTAssertFalse(plan.isEmpty)
    }

    func testDiffNothingChangedAndRemoved() {
        let a = ShareFile(path: "a", size: 1, hash: "h")
        XCTAssertTrue(ShareDiffRules.plan(uploaded: [a], current: [a]).isEmpty)
        let plan = ShareDiffRules.plan(uploaded: [a, ShareFile(path: "gone", size: 1, hash: "x")], current: [a])
        XCTAssertEqual(plan.remove, ["gone"])
        XCTAssertFalse(plan.isEmpty)
    }

    func testUploadOrderIsSmallMeaningfulFilesFirst() {
        let files = [ShareFile(path: "T layers/screen.mp4", size: 900 << 20, hash: ""),
                     ShareFile(path: "T.mp4", size: 500 << 20, hash: ""),
                     ShareFile(path: "T voices/Sam.m4a", size: 20 << 20, hash: ""),
                     ShareFile(path: "T.edit.json", size: 2000, hash: ""),
                     ShareFile(path: "T.versions/a.version.json", size: 4000, hash: ""),
                     ShareFile(path: "session.json", size: 300, hash: "")]
        XCTAssertEqual(ShareDiffRules.order(files).map(\.path),
                       ["session.json", "T.edit.json", "T.versions/a.version.json", "T voices/Sam.m4a", "T layers/screen.mp4", "T.mp4"])
    }

    // MARK: paths

    private let folder = URL(fileURLWithPath: "/Users/sam/Documents/Greenroom/Maths - 2026-12-01 10-00", isDirectory: true)

    private func json(_ s: String) -> Data { Data(s.utf8) }
    private func parse(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:] }

    func testPathsInsideTheSessionBecomeRelative() throws {
        let doc = json(#"{"joins":[{"id":"x","path":"/Users/sam/Documents/Greenroom/Maths - 2026-12-01 10-00/take2.mp4","trimStart":0,"trimEnd":1}]}"#)
        let r = try XCTUnwrap(SharePathRules.rewrite(doc, sessionFolder: folder))
        XCTAssertTrue(r.changed)
        XCTAssertEqual(r.copies, [])
        let j = (parse(r.data)["joins"] as? [[String: Any]])?.first
        XCTAssertEqual(j?["relativePath"] as? String, "take2.mp4")
        XCTAssertEqual(j?["path"] as? String, "take2.mp4")
        XCTAssertFalse(String(decoding: r.data, as: UTF8.self).contains("/Users/sam"))
    }

    func testPathsOutsideTheSessionAreCopiedIntoSharedMedia() throws {
        let doc = json(#"{"edit":{"music":{"path":"/Users/sam/Music/theme.mp3","relativePath":null},"joins":[{"id":"y","path":"/Users/sam/Documents/Greenroom/Other - 2026-11-01 09-00/t.mp4","relativePath":"../Other - 2026-11-01 09-00/t.mp4"}]}}"#)
        let r = try XCTUnwrap(SharePathRules.rewrite(doc, sessionFolder: folder))
        XCTAssertEqual(r.copies.count, 2)
        XCTAssertTrue(r.copies.allSatisfy { $0.shared.hasPrefix("shared-media/") })
        XCTAssertTrue(r.copies.contains { $0.original == "/Users/sam/Music/theme.mp3" && $0.shared.hasSuffix("-theme.mp3") })
        let text = String(decoding: r.data, as: UTF8.self)
        XCTAssertFalse(text.contains("/Users/sam"), "the sharer's own paths never leave the Mac")
        XCTAssertFalse(text.contains(".."))
        let edit = parse(r.data)["edit"] as? [String: Any]
        let music = edit?["music"] as? [String: Any]
        XCTAssertEqual(music?["relativePath"] as? String, r.copies.first { $0.original.hasSuffix("theme.mp3") }?.shared)
    }

    func testRewriteIsDeterministicAndLeavesPlainFilesAlone() throws {
        let doc = json(#"{"music":{"path":"/Users/sam/Music/theme.mp3"}}"#)
        let a = try XCTUnwrap(SharePathRules.rewrite(doc, sessionFolder: folder))
        let b = try XCTUnwrap(SharePathRules.rewrite(doc, sessionFolder: folder))
        XCTAssertEqual(a.data, b.data)
        XCTAssertEqual(ShareHash.digest(of: a.data), ShareHash.digest(of: b.data))
        let plain = json(#"{"trim":[0,5]}"#)
        let r = try XCTUnwrap(SharePathRules.rewrite(plain, sessionFolder: folder))
        XCTAssertFalse(r.changed)
        XCTAssertEqual(r.data, plain)
        XCTAssertNil(SharePathRules.rewrite(Data("not json".utf8), sessionFolder: folder))
    }

    func testSameFileGetsOneCopyNameButNamesDifferByPlace() {
        let a = SharePathRules.sharedName(for: "/a/theme.mp3"), b = SharePathRules.sharedName(for: "/b/theme.mp3")
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a, SharePathRules.sharedName(for: "/a/theme.mp3"))
    }

    func testLocalizeGivesTheReceiverRealPaths() throws {
        let received = URL(fileURLWithPath: "/Users/kim/Documents/Greenroom/Shared/Maths (from Sam)", isDirectory: true)
        let doc = json(#"{"music":{"path":"shared-media/ab12cd34-theme.mp3","relativePath":"shared-media/ab12cd34-theme.mp3"},"joins":[{"id":"x","path":"take2.mp4","relativePath":"take2.mp4"}]}"#)
        let out = parse(SharePathRules.localize(doc, sessionFolder: received))
        XCTAssertEqual((out["music"] as? [String: Any])?["path"] as? String, received.path + "/shared-media/ab12cd34-theme.mp3")
        XCTAssertEqual(((out["joins"] as? [[String: Any]])?.first)?["path"] as? String, received.path + "/take2.mp4")
        // A path that tries to climb out is left alone.
        let bad = json(#"{"music":{"path":"../../etc/passwd","relativePath":"../../etc/passwd"}}"#)
        XCTAssertEqual((parse(SharePathRules.localize(bad, sessionFolder: received))["music"] as? [String: Any])?["path"] as? String, "../../etc/passwd")
    }

    func testMissingFilesSentence() {
        XCTAssertEqual(SharePathRules.missingLine(["a.mp3"]), "These files are used by the edit but are not on this Mac any more: a.mp3.")
        XCTAssertTrue(SharePathRules.missingLine(["a", "b", "c", "d", "e"]).hasSuffix("and 2 more."))
    }

    func testEmailParsing() {
        let r = ShareEmailRules.parse("a@x.com, b@y.org\nA@X.com; bad, c@z")
        XCTAssertEqual(r.valid, ["a@x.com", "b@y.org"])
        XCTAssertEqual(r.invalid, ["bad", "c@z"])
        XCTAssertEqual(ShareEmailRules.parse("").valid, [])
        XCTAssertTrue(ShareStatusRules.canShare(emails: ["a@x.com"]))
        XCTAssertFalse(ShareStatusRules.canShare(emails: []))
    }

    func testSharedFolderNameAndWords() {
        XCTAssertEqual(ShareSizeRules.shareName(title: "Maths: 2/3"), "Maths- 2-3")
        XCTAssertEqual(ShareSizeRules.shareName(title: "  "), "Session")
        XCTAssertEqual(ShareSizeRules.shareName(title: String(repeating: "a", count: 300)).count, 200)
        XCTAssertFalse(ShareSizeRules.usesStreamUpload(size: 250 << 20))
        XCTAssertTrue(ShareSizeRules.usesStreamUpload(size: (250 << 20) + 1))
        let now = Date(timeIntervalSince1970: 100_000)
        XCTAssertEqual(ShareAgoRules.line(now.addingTimeInterval(-30), now: now), "just now")
        XCTAssertEqual(ShareAgoRules.line(now.addingTimeInterval(-180), now: now), "3 min ago")
        XCTAssertEqual(ShareAgoRules.line(now.addingTimeInterval(-7200), now: now), "2 hours ago")
        XCTAssertEqual(ShareAgoRules.line(now.addingTimeInterval(-90_000), now: now), "yesterday")
        XCTAssertEqual(ShareAgoRules.people(1), "1 person")
        XCTAssertEqual(ShareAgoRules.people(2), "2 people")
    }
}
