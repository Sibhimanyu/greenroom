import XCTest

/// Per-person section limits (ShareScopeRules.swift, ShareModalRules.swift, CarrierRules.shareBody) and the section clips' rules (SectionClipRules.swift).
final class ShareScopeRulesTests: XCTestCase {
    private let one = SharePersonScope(sections: ["s0000000b"], video: .part)

    func testAScopeIsForCanViewOnly() {
        XCTAssertTrue(ShareScopeRules.scopeAllowed(role: .viewer))
        XCTAssertFalse(ShareScopeRules.scopeAllowed(role: .editor))
        XCTAssertEqual(ShareScopeRules.effective(one, role: .viewer), one)
        XCTAssertNil(ShareScopeRules.effective(one, role: .editor))
        XCTAssertNil(ShareScopeRules.effective(SharePersonScope(sections: []), role: .viewer))
        XCTAssertNil(ShareScopeRules.scopeAfterRoleChange(one, to: .editor))
    }

    func testReasons() {
        XCTAssertNil(ShareScopeRules.problem(role: .viewer, scope: one, wantsSections: true))
        XCTAssertEqual(ShareScopeRules.problem(role: .viewer, scope: nil, wantsSections: true), "Tick at least one section.")
        XCTAssertEqual(ShareScopeRules.problem(role: .editor, scope: one, wantsSections: true), "Section sharing is for Can view.")
        XCTAssertNil(ShareScopeRules.problem(role: .viewer, scope: nil, wantsSections: false))
        XCTAssertEqual(ShareModalRules.shareReason(readiness: .ready, pending: 1, typed: "", anotherJob: false, ownJobRunning: false, scopeProblem: "Tick at least one section."),
                       "Tick at least one section.")
    }

    func testScopeEqualityIgnoresOrderAndDuplicates() {
        XCTAssertEqual(SharePersonScope(sections: ["b", "a", "a"]), SharePersonScope(sections: ["a", "b"]))
    }

    func testTheLineUnderAPerson() {
        let names = ["s0000000b": "Asha's talk", "s0000000c": "Ravi", "s0000000d": "Kim"]
        XCTAssertEqual(ShareScopeRules.line(one, names: names), "Shared: Asha's talk \u{B7} only their part")
        XCTAssertEqual(ShareScopeRules.line(SharePersonScope(sections: ["s0000000b", "s0000000c"], video: .whole), names: names),
                       "Shared: Asha's talk, Ravi \u{B7} whole video, their feedback")
        XCTAssertEqual(ShareScopeRules.line(SharePersonScope(sections: ["s0000000b", "s0000000c", "s0000000d"]), names: names),
                       "Shared: 3 sections \u{B7} only their part")
        XCTAssertNil(ShareScopeRules.line(nil, names: names))
        XCTAssertEqual(ShareScopeRules.menuTitle(nil), "Whole session")
        XCTAssertEqual(ShareScopeRules.menuTitle(one), "1 section")
        XCTAssertEqual(ShareVideoMode.part.title, "Only their part")
        XCTAssertEqual(ShareVideoMode.whole.title, "Whole video, their feedback")
    }

    func testRowsCarryTheScopeOnlyForViewers() {
        let rows = ShareModalRules.rows(host: "me@x.com", existing: [("a@x.com", .viewer), ("b@x.com", .editor)], draft: [("C@x.com", .viewer)],
                                        scopes: ["a@x.com": one, "b@x.com": one, "c@x.com": one])
        XCTAssertEqual(rows.map(\.email), ["me@x.com", "a@x.com", "b@x.com", "C@x.com"])
        XCTAssertEqual(rows[1].scope, one)
        XCTAssertNil(rows[2].scope, "Can edit is never limited")
        XCTAssertEqual(rows[3].scope, one)
    }

    func testShareBodyAddsTheScopeOnlyWhenThereIsOne() throws {
        func obj(_ d: Data) throws -> [String: Any] { try XCTUnwrap(try JSONSerialization.jsonObject(with: d) as? [String: Any]) }
        XCTAssertNil(try obj(CarrierRules.shareBody(email: "a@x.com", role: .viewer))["scope"])
        let scoped = try obj(CarrierRules.shareBody(email: "a@x.com", role: .viewer, scope: one))
        let scope = try XCTUnwrap(scoped["scope"] as? [String: Any])
        XCTAssertEqual(scope["mode"] as? String, "sections")
        XCTAssertEqual(scope["sections"] as? [String], ["s0000000b"])
        XCTAssertEqual(scope["video"] as? String, "part")
        let whole = try obj(CarrierRules.shareBody(email: "a@x.com", role: .viewer, wholeIfNone: true))
        XCTAssertEqual((whole["scope"] as? [String: Any])?["mode"] as? String, "whole")
        XCTAssertNil(try obj(CarrierRules.shareBody(email: "a@x.com", role: .editor, wholeIfNone: true))["scope"])
        XCTAssertNil(try obj(CarrierRules.shareBody(email: "a@x.com", role: .editor, scope: one))["scope"])
    }

    func testARecordKeepsScopesAndDropsThemForEditors() {
        var r = ShareRecord(folderPath: "/f", title: "T", recipients: ["a@x.com", "b@x.com"], role: .viewer, note: "", options: ShareOptions(includeChat: true, includeQuestions: false))
        r.personRoles = ["a@x.com": .viewer, "b@x.com": .editor]
        r.personScopes = ["a@x.com": one, "b@x.com": one]
        XCTAssertEqual(ShareStatusRules.scope(for: "A@x.com", in: r), one)
        XCTAssertNil(ShareStatusRules.scope(for: "b@x.com", in: r))
        let back = try? JSONDecoder().decode(ShareRecord.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back?.personScopes, r.personScopes)
    }

    func testAnOldRecordWithoutScopesIsWhole() throws {
        let old = #"{"folderPath":"/f","title":"T","recipients":[],"role":"viewer","note":"","options":{"includeChat":true,"includeQuestions":false},"remoteFolders":{},"uploaded":[],"remoteFileIDs":{},"sharedWith":[],"created":"","jobOpen":false,"stopped":false}"#
        let r = try JSONDecoder().decode(ShareRecord.self, from: Data(old.utf8))
        XCTAssertNil(r.personScopes)
        XCTAssertNil(ShareStatusRules.scope(for: "a@x.com", in: r))
    }

    func testSectionOnlyIs403WithItsCodeAndSaysWatchOnTheWeb() {
        let body = Data(#"{"code":"section_only","error":"x"}"#.utf8)
        XCTAssertEqual(CarrierRules.problem(status: 403, body: body), .sectionOnly)
        XCTAssertEqual(ShareProblem.sectionOnly.message, "This session was shared with you in part. Watch it on the web.")
        XCTAssertFalse(ShareProblem.sectionOnly.isRetryable)
        XCTAssertTrue(ShareProblem.sectionOnly.stopsEverything)
        XCTAssertEqual(CarrierRules.problem(status: 403, body: Data("{}".utf8)), .accessRemoved)
    }

    func testPruneDropsRemovedSections() {
        XCTAssertEqual(ShareScopeRules.pruned(SharePersonScope(sections: ["a", "b"]), existing: ["a"]), SharePersonScope(sections: ["a"]))
        XCTAssertNil(ShareScopeRules.pruned(SharePersonScope(sections: ["b"]), existing: ["a"]))
    }

    // MARK: Clips

    func testWantedClipsReadOnlyTheWantedList() {
        let json = #"{"clips":[{"section":"s0000000c","startMs":1,"endMs":9}],"wanted":[{"section":"s0000000b","name":"Asha","takeNo":1,"startMs":60000,"endMs":120000,"fileName":"s0000000b-2.mp4"},{"section":"bad","startMs":1,"endMs":9},{"section":"s0000000d","startMs":9,"endMs":9}]}"#
        let w = SectionClipRules.decodeWanted(Data(json.utf8))
        XCTAssertEqual(w, [SectionClipRules.Want(sectionID: "s0000000b", name: "Asha", takeNo: 1, startMs: 60_000, endMs: 120_000, fileName: "s0000000b-2.mp4")])
        XCTAssertTrue(SectionClipRules.decodeWanted(Data("nope".utf8)).isEmpty)
    }

    func testClipBodiesFollowTheContract() throws {
        let w = SectionClipRules.Want(sectionID: "s0000000b", name: "Asha", takeNo: 1, startMs: 60_000, endMs: 120_000, fileName: "s0000000b-2.mp4")
        let c = try XCTUnwrap(try JSONSerialization.jsonObject(with: SectionClipRules.createBody(w, size: 99, lengthMs: 61_000)) as? [String: Any])
        XCTAssertEqual(Set(c.keys), ["section", "startMs", "endMs", "name", "size", "lengthMs"])
        XCTAssertEqual(c["name"] as? String, "s0000000b-2.mp4")
        let m = try XCTUnwrap(try JSONSerialization.jsonObject(with: SectionClipRules.commitBody(fileID: "F", size: 99, clipStartMs: 58_000, lengthMs: 62_000)) as? [String: Any])
        XCTAssertEqual(Set(m.keys), ["fileId", "size", "clipStartMs", "lengthMs"])
    }

    func testStartAndNames() {
        let s = SectionClipRules.decodeStart(Data(#"{"id":"c9","existing":true,"state":"uploading","folderId":"F1","fileId":"","upDone":5}"#.utf8))
        XCTAssertEqual(s, SectionClipRules.Start(id: "c9", folderID: "F1", fileID: nil, existing: true, upDone: 5))
        XCTAssertNil(SectionClipRules.decodeStart(Data("{}".utf8)))
        XCTAssertEqual(SectionClipRules.jobTitle("Asha"), "Asha\u{2019}s part")
        XCTAssertEqual(SectionClipRules.jobTitle("Chris"), "Chris\u{2019} part")
        XCTAssertEqual(SectionClipRules.jobTitle(""), "A section")
    }

    func testOnlyAPartShareNeedsClipsAndEachIsMadeOnce() {
        XCTAssertTrue(SectionClipRules.needsClips(one))
        XCTAssertFalse(SectionClipRules.needsClips(SharePersonScope(sections: ["s0000000b"], video: .whole)))
        XCTAssertFalse(SectionClipRules.needsClips(nil))
        let w = SectionClipRules.Want(sectionID: "s0000000b", name: "A", takeNo: 1, startMs: 0, endMs: 5)
        XCTAssertEqual(SectionClipRules.toMake([w], active: [], folder: "/f"), [w])
        XCTAssertTrue(SectionClipRules.toMake([w], active: [SectionClipRules.jobID(folder: "/f", sectionID: "s0000000b")], folder: "/f").isEmpty)
    }

    func testTheCutStartsAtTheKeyframeNeverAfterTheStart() {
        XCTAssertEqual(SectionClipRules.range(startMs: 60_000, endMs: 120_000, keyframeMs: 58_400).fromMs, 58_400)
        XCTAssertEqual(SectionClipRules.range(startMs: 60_000, endMs: 120_000, keyframeMs: 61_000).fromMs, 60_000)
        XCTAssertEqual(SectionClipRules.range(startMs: 60_000, endMs: 120_000, keyframeMs: nil).fromMs, 60_000)
    }

    func testEditBodyAndSectionList() throws {
        let e = SectionRules.Edit(cid: "c", action: .move, id: "s0000000b", name: nil, startMs: 5, endMs: nil, takeNo: nil, email: nil)
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: SectionClipRules.editBody(e)) as? [String: Any])
        XCTAssertEqual(o["action"] as? String, "move"); XCTAssertEqual(o["startMs"] as? Int, 5); XCTAssertEqual(o["id"] as? String, "s0000000b")
        let list = SectionClipRules.decodeSections(Data(#"{"sections":[{"id":"s0000000b","name":"Asha","takeNo":1,"startMs":0,"endMs":10,"assignee":{"email":"a@x.com","name":"A"},"source":"auto","slot":1}]}"#.utf8))
        XCTAssertEqual(list?.first?.assignee?.email, "a@x.com")
        XCTAssertNil(SectionClipRules.decodeSections(Data("{}".utf8)))
    }
}
