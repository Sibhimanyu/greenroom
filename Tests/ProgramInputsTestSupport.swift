import Foundation

/// R123: tests drive the director with snapshots, as the coordinator does. These helpers edit the last snapshot and hand the
/// result over, so a test says what changed and the director finds the edge itself.
extension ProgramDirector {
    /// Edits the last snapshot and gives the new one to the director.
    @discardableResult
    mutating func set(now: TimeInterval = 0, _ edit: (inout ProgramInputs) -> Void) -> Decision? {
        var next = state.inputs
        edit(&next)
        return update(next, now: now)
    }

    /// My screen on or off (`ownShareStatus.screenIsChosen`): the Room says so, and shows it as the share when nobody else shares.
    @discardableResult
    mutating func ownerShare(_ on: Bool, now: TimeInterval = 0) -> Decision? {
        set(now: now) {
            $0.room.ownScreenChosen = on
            if on, $0.room.share == nil { $0.room.share = ShotTileRules.Share(sharerID: SpeakerDwell.owner) }
            if !on, $0.room.share?.sharerID == SpeakerDwell.owner { $0.room.share = nil }
        }
    }

    /// The clock: the Room as it is now (my own screen carries over), then a tick.
    @discardableResult
    mutating func tick(_ room: Room, now: TimeInterval) -> Decision? {
        let decision = set(now: now) {
            let mine = $0.room.ownScreenChosen
            $0.room = room
            $0.room.ownScreenChosen = mine
            if mine, $0.room.share == nil { $0.room.share = ShotTileRules.Share(sharerID: SpeakerDwell.owner) }
        }
        return handle(.tick(now: now)) ?? decision
    }

    /// Someone starts sharing (a tick that finds the share).
    @discardableResult
    mutating func shareStarted(by sharer: UInt32, now: TimeInterval) -> Decision? {
        var room = state.room
        room.share = ShotTileRules.Share(sharerID: sharer)
        return tick(room, now: now)
    }

    /// Someone else's share ended, with `otherPeople` left in the room (a share is first there if the test never said so).
    @discardableResult
    mutating func shareEnded(otherPeople: Int, now: TimeInterval) -> Decision? {
        if state.room.share == nil { set(now: now) { $0.room.share = ShotTileRules.Share(sharerID: 10) } }
        return set(now: now) {
            $0.room.share = nil
            $0.room.others = (0..<otherPeople).map { PanelPerson(id: 100 + UInt32($0), name: "P\($0)") }
        }
    }
}
