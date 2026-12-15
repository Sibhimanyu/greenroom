//
//  MeetingCameraRules.swift
//  Greenroom
//
//  Spec: studio-recording R113. The meeting toolbar's camera menu lists Zoom's cameras, but which camera films is
//  Greenroom's one answer (`CameraSetup.main`), the same way the microphone menu follows `micDeviceUID` (R98.1). So the
//  tick is the Zoom entry that IS the camera in use (never Zoom's own selection), and a pick that is a camera the Mac
//  knows becomes the main camera like a pick on Home. Foundation only (with MeetingMicRules); the tests compile this
//  file as it is.
//
import Foundation

enum MeetingCameraRules {
    typealias Device = (id: String, name: String)

    /// The Mac's own id for a camera picked from Zoom's list: the camera with that id, else the one with that name.
    /// Nil when it is not one Greenroom can film (then only Zoom's choice changes).
    static func localUID(forPickedID id: String, name: String, among local: [Device]) -> String? {
        MeetingMicRules.localUID(forPickedID: id, name: name, among: local)
    }

    /// The Zoom entry to tick: the one that is the camera in use (same id, else same name). Nil when none matches, so
    /// the menu shows no tick rather than Zoom's own, different, one.
    static func selectedID(zoom: [Device], inUse: Device?) -> String? {
        guard let inUse else { return nil }
        if !inUse.id.isEmpty, let hit = zoom.first(where: { $0.id == inUse.id }) { return hit.id }
        if !inUse.name.isEmpty, let hit = zoom.first(where: { $0.name == inUse.name }) { return hit.id }
        return nil
    }
}
