//
//  MeetingMicRules.swift
//  Greenroom
//
//  The microphone is one choice (`CoordinatorController.micDeviceUID`): the recorder, the meeting and the shared-sound
//  route all follow it. Two small decisions kept out of the controls so every way of picking one agrees
//  (studio-recording R98.1). Foundation only.
//

import Foundation

enum MeetingMicRules {

    /// Whether a changed microphone is told to Zoom now. During the Start (`starting`) and while the meeting is live
    /// (`live`). It used to read only the Start flag, so a pick made mid-meeting from Home or Settings reached the
    /// recorder but never the meeting.
    static func appliesToMeeting(starting: Bool, live: Bool, clientReady: Bool) -> Bool {
        clientReady && (starting || live)
    }

    /// The Mac's own id for a microphone picked from Zoom's list (the meeting toolbar's audio menu): the device with that
    /// id, else the one with that name. Nil when it is not one the recorder can open (then only Zoom's choice changes).
    static func localUID(forPickedID id: String, name: String, among local: [(id: String, name: String)]) -> String? {
        if !id.isEmpty, let hit = local.first(where: { $0.id == id }) { return hit.id }
        if !name.isEmpty, let hit = local.first(where: { $0.name == name }) { return hit.id }
        return nil
    }
}
