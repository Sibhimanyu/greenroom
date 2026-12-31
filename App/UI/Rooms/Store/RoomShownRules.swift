//
//  RoomShownRules.swift
//  Greenroom Rooms
//
//  Only what is really there (day 19): a choice, row or line is offered when it would do or show something now.
//  The facts, and what each surface makes of them.
//

import Foundation

/// A fact that drops and comes back by itself: a guest, a camera, a laptop's screen.
enum RoomShownFact: Hashable { case somebody, camera, laptopScreen(Int) }

/// What of yours is being shared.
enum RoomShownShare: Equatable { case screen, window, whiteboard }

/// A fact that has just gone still counts for a moment, so nothing flickers.
struct RoomShownHold {
    static let seconds = 2.0
    private var there: Set<RoomShownFact> = []
    private var gone: [RoomShownFact: Double] = [:]

    /// The facts gone less than `seconds` ago, at `now`.
    mutating func step(_ facts: Set<RoomShownFact>, at now: Double) -> Set<RoomShownFact> {
        for fact in there.subtracting(facts) where gone[fact] == nil { gone[fact] = now }
        for fact in facts { gone[fact] = nil }
        gone = gone.filter { now - $0.value < Self.seconds }
        there = facts.union(gone.keys)
        // What is only held is not asked to start over at the next step.
        return Set(gone.keys)
    }

    /// Read while the list is built, before this step: there now, or counted a moment ago.
    func holds(_ fact: RoomShownFact, _ isThere: Bool) -> Bool { isThere || there.contains(fact) }
}

enum RoomShownRules {

    /// The pill says people can ask: there is a code for them, or a question has come.
    static func questionsPill(on: Bool, hasCode: Bool, waiting: Bool, problem: Bool, signedOut: Bool) -> Bool {
        on && !problem && !signedOut && (hasCode || waiting)
    }

    /// Why a recording can't be used, from what is known of its file. The Watch page and every list ask here.
    static func recordingProblem(there: Bool, saving: Bool, bytes: Int64, seconds: Double?) -> RoomWatchProblem? {
        if !there { return .missing }
        if saving { return .saving }
        // Zero is SessionThumbnails' answer for a file that would not open.
        if bytes == 0 || seconds == 0 { return .damaged }
        return nil
    }

    enum RecordingOffer: Equatable { case edit, send, saveCopy, copyLink, report, rename, finder, delete }

    /// What a recording offers, on its Watch page and on its row alike. Saving: nothing. Damaged: what helps.
    static func recordingOffers(_ problem: RoomWatchProblem?, canEdit: Bool, hasLink: Bool, canDelete: Bool,
                                hasReport: Bool = false) -> [RecordingOffer] {
        let delete: [RecordingOffer] = canDelete ? [.delete] : []
        let report: [RecordingOffer] = hasReport ? [.report] : []
        switch problem {
        case nil:
            return (canEdit ? [.edit] : []) + [.send, .saveCopy] + (hasLink ? [.copyLink] : []) + report + [.rename, .finder] + delete
        // The report is words: a video that will not play takes nothing from it.
        case .damaged, .otherPlayer: return report + [.finder] + delete
        // Gone: there is nothing left to delete. Its page has Back.
        case .missing: return []
        case .saving, .cloudOnly, .downloading, .away: return []
        }
    }

    /// The More menu of one recording, on its row and on its Watch page. `asButtons`: the Watch page, where Edit and
    /// Send are buttons beside it.
    static func recordingMenu(_ problem: RoomWatchProblem?, canEdit: Bool, hasLink: Bool, canDelete: Bool,
                              asButtons: Bool, hasReport: Bool = false) -> [RecordingOffer] {
        recordingOffers(problem, canEdit: canEdit, hasLink: hasLink, canDelete: canDelete, hasReport: hasReport)
            .filter { !asButtons || ($0 != .edit && $0 != .send) }
    }

    /// A session with no full video: what is there to do with a folder.
    static func heldMenu(canDelete: Bool, hasReport: Bool = false) -> [RecordingOffer] {
        (hasReport ? [.report] : []) + [.finder] + (canDelete ? [.delete] : [])
    }

    /// The card after Stop: only what works on what was saved. Edit under the Watch page's own rule.
    static func savedCard(_ problem: RoomWatchProblem?, canEdit: Bool) -> (watch: Bool, edit: Bool, send: Bool, finder: Bool) {
        let offers = recordingOffers(problem, canEdit: canEdit, hasLink: false, canDelete: false)
        return (problem == nil || problem == .cloudOnly || problem == .downloading, offers.contains(.edit),
                offers.contains(.send), problem != nil && offers.contains(.finder))
    }

    /// "Free up space": the largest first, each saying what it takes. One with no file here says nothing and comes last.
    static func largestFirst(_ rows: [RoomRecording], bytes: (String) -> Int64) -> [RoomRecording] {
        rows.map { (row: $0, bytes: bytes($0.id)) }
            .sorted { $0.bytes > $1.bytes }
            .map { item in
                var row = item.row
                if item.bytes > 0 { row.size = ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) }
                return row
            }
    }

    /// The pages the list stays sorted by size on.
    static func keepsLargestFirst(_ page: RoomsPage) -> Bool { page == .recordings || page == .watch }

    /// "Copy link" on a row: what was done, in the row's words.
    static func copyLink(_ link: String?, copy: (String) -> Void) -> String {
        guard let link else { return linkOff }
        copy(link)
        return "Link copied"
    }

    static let linkOff = "The link is off"

    /// Said on a row in place of where it is kept.
    static let endedEarlyLine = "Ended early when Greenroom closed. What was recorded is here."

    static let notSavedTitle = "Not saved"
    static let notSavedLine = "This recording could not be saved."

    static func recordingProblemWords(_ problem: RoomWatchProblem?) -> String? {
        switch problem {
        case .saving: return "Saving\u{2026}"
        case .damaged: return "Can\u{2019}t be played"
        case .missing: return "Its file is gone"
        case .away: return "Drive not connected"
        case .otherPlayer: return "MKV, opens in another app"
        case .cloudOnly, .downloading, nil: return nil
        }
    }

    /// "Guests can join when this room opens": there while pressing it would do something. On, it can be turned off.
    static func guestsSwitch(on: Bool, canWork: Bool) -> Bool { on || canWork }

    /// An arrow is for a choice. One row is none, unless it is the way to get the thing at all.
    static func showsArrow(camera: Bool, rows: Int, noCamera: Bool) -> Bool {
        rows > 1 || (rows == 1 && camera && noCamera)
    }

    /// Find is for more than can be seen at once.
    static func showsFind(recordings: Int) -> Bool { recordings >= 6 }
}

extension RoomModel {
    private var somebodyHere: Bool { people.contains { $0.isRemote && !$0.isYou && !$0.isYourDevice } }

    /// Somebody else is in the call, or was a moment ago.
    var hasSomebodyElse: Bool { somebodyHere || lingering.contains(.somebody) }
    var hasCameraConnected: Bool { !cameraChoices.isEmpty || lingering.contains(.camera) }

    /// A recording layout would differ from another: a second person or a screen. One already chosen keeps its door,
    /// so it can be turned off.
    var hasLayoutChoice: Bool {
        onStage.count > 1 || lingering.contains(.somebody) || sharer != nil || iAmSharing
            || separate != nil || layoutPanel != nil
    }

    var showsQuestionsPill: Bool {
        RoomShownRules.questionsPill(on: room.questionsOn, hasCode: !code.isEmpty, waiting: !questions.isEmpty,
                                     problem: questionsProblem != nil, signedOut: questionsSignIn != nil)
    }
}
