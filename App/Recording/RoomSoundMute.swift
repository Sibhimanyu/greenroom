//
//  RoomSoundMute.swift
//  Greenroom Rooms
//
//  Mute while the shared sound rides in your microphone (meeting-audio R11.12): the call stays unmuted, so the shared
//  sound goes on, and your voice is silenced here. These are the decisions about the call's own mute around that, and
//  how long to wait before trying again what was lost. Foundation only.
//

import Foundation

struct RoomSoundMute {
    /// Once the call is seen unmuted for the shared sound, how long it has to ask for our microphone.
    static let patience: TimeInterval = 1
    /// After an unmute was asked, "muted" is not believed for this long (commands may still be landing) ...
    static let settle: TimeInterval = 1.5
    /// ... and, when the call was never seen unmuted and only a new mute was asked, for this long.
    static let unanswered: TimeInterval = 5
    /// How long our microphone waits for the call's mute before a silent one takes its place.
    static let leavePatience: TimeInterval = 3

    /// The call's mute is one this app asked for: only that one is ever lifted.
    private(set) var ours = false
    /// Our microphone is to be let go, and waits for the call's mute first.
    private(set) var leaving = false
    /// The call was unmuted and never asked for our microphone: not trusted again until it is taken anew or it asks.
    private(set) var distrusted = false
    /// The last unmute asked of the call, until "muted" can be believed again.
    private var lift: Date?
    private var seenUnmuted = false
    private var askedSince = false
    /// We unmuted the call for the shared sound and it has not asked for our microphone yet; from when it showed unmuted.
    private var awaiting = false
    private var openSince: Date?
    private var leavingSince: Date?

    enum Step: Equatable { case none, unmuteCall, muteCall }
    enum Release: Equatable { case now, muteCallFirst, swapForSilence }

    /// An unmute may still be on its way: nothing the call says about "muted" is believed yet.
    var doubtful: Bool { lift != nil }

    /// The call has just taken our microphone.
    mutating func taken() { distrusted = false; awaiting = false; openSince = nil }

    /// Whether your voice can be silenced here, with the call left unmuted.
    func riding(installed: Bool, taken: Bool) -> Bool { !leaving && installed && taken && !distrusted }

    /// Whether silencing our microphone really silences you: the call has it in place of its own.
    func oursHolds(installed: Bool, taken: Bool) -> Bool { installed && taken && !distrusted }

    /// The app asked the call to mute.
    mutating func asked() {
        ours = true
        awaiting = false
        openSince = nil
        if lift != nil { askedSince = true }
    }

    /// The app asked the call to unmute.
    mutating func lifted(at now: Date) { lift = now; seenUnmuted = false; askedSince = false }

    /// What the call says, as far as it can be believed: "muted" after an unmute was asked counts only once it has been
    /// seen unmuted, or a new mute was asked, and the old command has had time to land. A host's mute is always believed.
    mutating func trusted(callMuted: Bool, hostMuted: Bool, now: Date) -> Bool {
        guard callMuted else {
            if lift != nil { seenUnmuted = true }
            return false
        }
        guard let at = lift, !hostMuted else { return true }
        guard seenUnmuted || askedSince,
              now.timeIntervalSince(at) >= (seenUnmuted ? Self.settle : Self.unanswered) else { return false }
        lift = nil
        return true
    }

    /// A look, on every press and twice a second. `firstLook` is the first at this call's sound: muted then with the
    /// room muted is the room's own "join muted". `sending`: the call is asking for our microphone's sound.
    mutating func look(roomMuted: Bool, callMuted: Bool, hostMuted: Bool, riding: Bool, sending: Bool,
                       firstLook: Bool, now: Date) -> Step {
        // It asked for our microphone after all (a slow call).
        if distrusted && sending { distrusted = false; ours = true }
        guard roomMuted else { ours = false; awaiting = false; openSince = nil; return .none }
        if firstLook && callMuted { ours = true }
        if hostMuted { ours = false }
        if awaiting {
            if sending {
                awaiting = false
                openSince = nil
            } else if !callMuted {
                let since = openSince ?? now
                openSince = since
                if now.timeIntervalSince(since) >= Self.patience {
                    awaiting = false
                    openSince = nil
                    distrusted = true
                    asked()
                    return .muteCall
                }
            }
        }
        guard riding, callMuted, ours, !hostMuted else { return .none }
        ours = false
        awaiting = true
        openSince = nil
        lifted(at: now)
        return .unmuteCall
    }

    /// Our microphone is to be let go. With your voice held, the call's own mute has to be in place (and believed)
    /// first; a call that never says so gets a silent microphone in our place instead.
    mutating func release(voiceHeld: Bool, callOver: Bool, callMuted: Bool, hostMuted: Bool, now: Date) -> Release {
        if callOver { lift = nil }
        let muted = !callOver && trusted(callMuted: callMuted, hostMuted: hostMuted, now: now)
        awaiting = false
        openSince = nil
        guard voiceHeld, !callOver, !muted else {
            keep()
            return .now
        }
        leaving = true
        asked()
        let since = leavingSince ?? now
        leavingSince = since
        return now.timeIntervalSince(since) >= Self.leavePatience ? .swapForSilence : .muteCallFirst
    }

    /// The shared sound wants our microphone again before it was let go, or it is gone.
    mutating func keep() { leaving = false; leavingSince = nil }
}

/// Trying again what was lost, each time after a longer wait.
struct RoomRetry: Equatable {
    static let waits: [TimeInterval] = [1, 2, 4, 8, 16, 30]
    /// Up this long, the next loss starts the waits over.
    static let steady: TimeInterval = 30
    private(set) var failures = 0
    /// It has stayed out long enough to say so.
    private(set) var out = false
    private var workedAt: TimeInterval?

    /// The wait before the next try. `now` is uptime.
    mutating func failed(at now: TimeInterval) -> TimeInterval {
        if let at = workedAt, now - at >= Self.steady { failures = 0 }
        workedAt = nil
        failures += 1
        out = failures >= 2
        return Self.waits[min(failures, Self.waits.count) - 1]
    }

    mutating func worked(at now: TimeInterval) {
        out = false
        if workedAt == nil { workedAt = now }
    }
}

/// A room's tries at getting your voice into the call through our microphone, within one share. While ours is in and the
/// call has not asked for it, you are not heard: so the tries are few, and a second or third is given up sooner.
struct RoomSoundTries: Equatable {
    static let limit = 3
    static let retrySilence: TimeInterval = 1.5
    /// Tries after which no voice reached the call.
    private(set) var failed = 0
    /// The call has asked for ours since the last of them.
    private(set) var back = false

    var number: Int { min(failed + 1, Self.limit) }
    var usedUp: Bool { failed >= Self.limit }
    /// The room says the sound is out: a second try has failed too, and it has not come back.
    var out: Bool { failed >= 2 && !back }
    var terms: OwnSoundMicWatch.Terms {
        OwnSoundMicWatch.Terms(settle: OwnSoundMicWatch.roomSettle,
                               unaskedLimit: failed == 0 ? OwnSoundMicWatch.silenceLimit : Self.retrySilence,
                               tryNumber: number)
    }

    mutating func noVoice() { failed = min(failed + 1, Self.limit); back = false }
    mutating func asked() { back = true }
}
