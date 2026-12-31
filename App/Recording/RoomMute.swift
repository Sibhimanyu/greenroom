//
//  RoomMute.swift
//  Greenroom
//
//  Mute in a room silences you everywhere: the call, the recording and your own voice file. The recording gets
//  silence in your place, so its timing stays right.
//

import CoreMedia

enum RoomMute {
    /// The same buffer with every sample zero: same format, length and time. Nil if it can't be made, and then
    /// nothing is written.
    static func silenced(_ buffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let data = CMSampleBufferGetDataBuffer(buffer),
              let format = CMSampleBufferGetFormatDescription(buffer) else { return nil }
        let length = CMBlockBufferGetDataLength(data)
        var block: CMBlockBuffer?
        guard length > 0, CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block) == noErr, let block,
              CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: length) == noErr
        else { return nil }
        var out: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: CMSampleBufferGetNumSamples(buffer),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(buffer),
            packetDescriptions: nil, sampleBufferOut: &out) == noErr else { return nil }
        return out
    }

    /// A phone's microphone in a room: nothing of it is saved unless the host turned that phone's on. The everyday
    /// app (no room) records a paired phone as it always did.
    static func hearsPhone(roomIsOpen: Bool, turnedOn: Set<String>, id: String) -> Bool {
        !roomIsOpen || turnedOn.contains(id)
    }

    /// Which phones' microphones stay on: not one that has stopped being a camera since the last look, whatever
    /// stopped it, nor one that has left.
    static func stillOn(_ turnedOn: Set<String>, usedBefore: Set<String>, usedNow: Set<String>, here: Set<String>)
        -> Set<String> {
        turnedOn.intersection(here).subtracting(usedBefore.subtracting(usedNow))
    }

    /// The room's Mute reaches a phone's file too: silence in its place, so its timing stays right.
    static func samples(_ samples: [Float], muted: Bool) -> [Float] {
        muted ? [Float](repeating: 0, count: samples.count) : samples
    }

    /// A call keeps its own mute (the host or a shortcut may change it); the room follows its changes. `seen` is what
    /// the call said last. Returns the room's mute, and whether the call has to be muted to match it.
    static func follow(callMuted: Bool, roomMuted: Bool, seen: Bool?) -> (roomMuted: Bool, muteCall: Bool) {
        // First look at a call: a muted room stays muted in it.
        guard let seen else { return (roomMuted || callMuted, roomMuted && !callMuted) }
        // Muted here stays muted: only a press in the room unmutes. A call that forgets is asked again, every look,
        // until it says muted. A mute that is new in the call (the host) is followed.
        let muted = roomMuted || (callMuted && !seen)
        return (muted, muted && !callMuted)
    }
}

/// Whether something turned off in a room is off for the people in the call.
enum RoomOffState: Equatable {
    case settled
    /// Asked, and not yet confirmed.
    case turningOff
    /// Still not confirmed after `RoomOffWatch.patience`: said to the host.
    case unconfirmed
}

struct RoomOffWatch {
    static let patience: TimeInterval = 2
    private var since: Date?

    mutating func look(due: Bool, now: Date) -> RoomOffState {
        guard due else { since = nil; return .settled }
        let from = since ?? now
        since = from
        return now.timeIntervalSince(from) >= Self.patience ? .unconfirmed : .turningOff
    }

    func waited(_ now: Date) -> TimeInterval { since.map { now.timeIntervalSince($0) } ?? 0 }

    /// "Try again": the patience starts over.
    mutating func retry() { since = nil }
}

/// The room's Mute against the call, looked at on every press and twice a second. The call is asked first; only when it
/// has not answered for `swapAfter` is its microphone swapped for one that sends nothing. After a swap the SDK's own
/// microphone has to be seen coming back.
struct RoomMicKeeper {
    static let swapAfter: TimeInterval = 0.3

    struct Step: Equatable {
        var muted: Bool
        /// Ask the call to mute.
        var ask = false
        /// The silent microphone is to be in the call's place. False: give the call its own back.
        var hold = false
        var state = RoomOffState.settled
        /// Unmuted here, and the silent microphone is still in: guests can't hear you.
        var back = RoomOffState.settled
    }

    /// What the call said last.
    var seen: Bool?
    var watch = RoomOffWatch()
    var back = RoomOffWatch()

    /// `riding`: the shared sound is in your microphone, so your voice is silenced here and the call is left unmuted
    /// (`RoomSoundMute`): nothing is asked of it and nothing is swapped.
    mutating func look(roomMuted: Bool, inCall: Bool, onAudio: Bool, callMuted: Bool, silentIn: Bool,
                       riding: Bool = false, doubtful: Bool = false, now: Date) -> Step {
        var muted = roomMuted
        var due = false
        if inCall && onAudio {
            muted = RoomMute.follow(callMuted: callMuted, roomMuted: roomMuted, seen: seen).roomMuted
            seen = callMuted
            due = muted && !callMuted && !riding
        } else {
            seen = nil
        }
        let state = watch.look(due: due, now: now)
        // `doubtful`: an unmute may still be landing, so the silent microphone goes in without waiting.
        return Step(muted: muted, ask: due, hold: due && (doubtful || watch.waited(now) >= Self.swapAfter), state: state,
                    back: back.look(due: inCall && !muted && silentIn, now: now))
    }

    mutating func retry() {
        watch.retry()
        back.retry()
    }
}

/// What a room does about a recording that is stopping, has stopped, or slept (night 1). Pure.
enum RoomTakeRules {
    /// The room keeps a recording's folder until its file is closed: nothing copies or shares half a file.
    static func keepsFolderUntilClosed(roomIsOpen: Bool, recording: Bool, saving: Bool) -> Bool {
        roomIsOpen && (recording || saving)
    }

    /// Said when a recording stopped by itself. Never "saved" of a file that can't be played.
    static func stoppedWords(full: Bool, saved: Bool) -> String {
        let why = full ? "Recording stopped: this Mac is full." : "Recording stopped."
        return "\(why) \(saved ? "What you recorded is saved." : "Nothing usable was saved.")\(full ? " Free up space to record again." : "")"
    }

    static let guestSoundWords = "Participants\u{2019} voices are not being recorded."

    static func micLostWords(_ lost: String, using: String) -> String {
        "\(lost) was disconnected. Recording with \(using)."
    }

    /// The one check for "saved", asked by the room's card and by the notification.
    static func plays(_ seconds: Double) -> Bool { seconds > 0 }

    static func savedNotice(seconds: Double, title: String, body: String) -> (title: String, body: String) {
        plays(seconds) ? (title, body) : ("Recording not saved", "This recording could not be saved.")
    }

    static let nothingRecordedWords = "Nothing was recorded. No picture had arrived yet."

    /// A sleep during a recording, or nil when it was too short to tell of.
    static func sleptWords(_ seconds: TimeInterval) -> String? {
        guard seconds > 10 else { return nil }
        let minutes = max(1, Int((seconds / 60).rounded()))
        return "Your Mac slept for \(minutes) minute\(minutes == 1 ? "" : "s"). That time is not in the recording."
    }

    /// After the Mac wakes during a recording: what is not coming back, or nil.
    static func wakeWords(camera: Bool, microphone: Bool) -> String? {
        let what: String
        switch (camera, microphone) {
        case (true, true): return nil
        case (false, true): what = "your camera sends no picture"
        case (true, false): what = "your microphone sends no sound"
        case (false, false): what = "your camera and microphone send nothing"
        }
        return "After your Mac woke, \(what). What was recorded before is kept."
    }
}
