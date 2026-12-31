//
//  StageRecoveryRules.swift
//  Greenroom
//
//  Foundation-only decisions for a server restart (docs/specs/stage-webrtc.md S22): the service keeps the presenter room and the
//  co-host room in memory, so a deploy or a platform restart drops them while the Mac still shows its code. The Mac makes the
//  room again under the SAME code and carries on. This file decides when to, how long to wait, what the call says and what is
//  sent again; `PresenterRTC` and `CoHostService` do the plumbing.
//
import Foundation

enum StageRecoveryRules {
    /// Waits between tries at making the room again: at once, then 1 s, 2 s, 5 s, and 15 s from then on.
    static let delays: [TimeInterval] = [0, 1, 2, 5, 15]

    /// `attempt` counts from 0 (the first try after the room was found gone).
    static func delay(attempt: Int) -> TimeInterval {
        delays[min(max(attempt, 0), delays.count - 1)]
    }

    /// A reply that says the room is not there (forgotten by a restart, or the key does not fit it): make it again.
    /// Unknown code (404), ended (410) and refused (403) all come to the same step; the service's own answer decides.
    static func roomIsGone(status: Int) -> Bool { status == 403 || status == 404 || status == 410 }

    /// The body of the "make my room again" call. `resume` asks the service to leave a room that exists as it is (nobody dropped,
    /// no knock lost); without it a repeat call is the reset it always was.
    /// `mode` (S29): the Room screen mode (`share` | `room`), so the knock answer can carry it from the start.
    static func presenterBody(code: String, resume: Bool, mode: RoomScreenChoice.Mode? = nil) -> Data {
        var object: [String: Any] = ["code": code]
        if resume { object["resume"] = true }
        if let mode { object["mode"] = mode.rawValue }
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
    }

    /// The answer of `POST /api/stage/session` / `POST /api/cohost/<code>/open`.
    struct Made: Equatable {
        /// The presenter code (the co-host call has none: the caller's own code stands).
        var code: String?
        /// True when the service already had the room (nothing was lost); false when it made a new one; nil when it did not say
        /// (an older service: treat as made new).
        var existed: Bool?
    }

    static func decodePresenterMade(_ data: Data) -> Made? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let code = obj["presenterCode"] as? String, StageSignalRules.isPlausibleCode(code) else { return nil }
        return Made(code: code, existed: obj["existed"] as? Bool)
    }

    static func decodeCohostMade(_ data: Data) -> Made {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return Made(code: nil, existed: (obj?["created"] as? Bool).map { !$0 })
    }

    /// What the Mac sends or forgets once the room is back.
    struct Resend: Equatable {
        /// Forget the last signal number heard: a new room counts again (the service starts its numbers at its start time, so
        /// nothing older ever repeats). A room that was still there keeps its place.
        var resetSequence: Bool
        /// Knocks seen so far belonged to the old room.
        var clearKnocks: Bool
        /// The console snapshot (cards, overlay, layout, devices) goes up again (co-host room only).
        var sendSnapshot: Bool
        /// Read who is in and who knocks (co-host room only).
        var readListing: Bool
    }

    /// Presenter room: people who were let in are gone with the old tokens (the page knocks again by itself), so knocks clear;
    /// cards and overlay are not the service's (they travel on the direct connection once a presenter is back).
    static func presenterResend(_ made: Made) -> Resend {
        let kept = made.existed == true
        return Resend(resetSequence: !kept, clearKnocks: !kept, sendSnapshot: false, readListing: false)
    }

    /// Co-host room: the snapshot is the room's only copy of the console, so it goes up again whenever the room is new.
    static func cohostResend(_ made: Made) -> Resend {
        let kept = made.existed == true
        return Resend(resetSequence: !kept, clearKnocks: !kept, sendSnapshot: true, readListing: true)
    }

    /// The code the panel shows: the one the Mac holds stays on screen while the room is being made again (it is the same code).
    static func shownCode(held: String?, recovering: Bool, teamCode: String?) -> String? {
        if let held { return held }
        return recovering ? teamCode : nil
    }

    /// One line for the session log. `status` 0 = no answer at all.
    static func logLine(what: String, attempt: Int, status: Int?, waiting: TimeInterval?) -> String {
        var line = "\(what): making the room again (try \(attempt + 1))"
        if let status { line += status == 0 ? ", no answer from the service" : ", the service said \(status)" }
        if let waiting { line += waiting == 0 ? ", trying again at once" : ", trying again in \(Int(waiting)) s" }
        return line
    }
}
