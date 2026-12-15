//
//  RecordCameraRules.swift
//  Greenroom
//
//  Spec: studio-recording R81. Record mode's Camera pop-out is a plain list of camera sources, each on or off. The
//  number selected is the number of sources (none: camera off; one; two, the most Record mode lays out), and the
//  Recording tile picks the layout for that number (R77). A tap becomes the same `CameraModeRules.Change` the Meeting
//  mode's pop-out writes (Two cameras, auto-switch off), so one coordinator path applies it. The look (background,
//  is one saved setting for the camera picture (Record mode shows no Mirror, R81.4), so each selected row opens the same controls.
//  Foundation only (with CameraModeRules); the tests compile this file as it is.
//
import Foundation

enum RecordCameraRules {
    /// The most cameras one recording lays out.
    static let maxCameras = 2
    static let capNote = "A recording holds up to two cameras. Turn one off to add another."

    /// The cameras on, main first. Nothing with the camera off. R113: the cameras in use, not the saved second.
    static func selected(_ state: CameraModeRules.State, off: Bool) -> [String] {
        guard !off else { return [] }
        return [state.main, state.secondInUse].compactMap { $0 }.filter { !$0.isEmpty }
    }

    enum Tap: Equatable {
        case cameraOff
        case change(CameraModeRules.Change)
        /// A third camera was asked for: not taken, with the one calm line.
        case full(String)
    }

    /// R81.2: a row tapped. Off: that camera alone. Selected: turned off (the other, if any, becomes the only camera).
    /// Not selected: the second camera, or the cap line when two are already on.
    static func tap(_ uid: String, state: CameraModeRules.State, off: Bool) -> Tap {
        let on = selected(state, off: off)
        func one(_ id: String) -> Tap {
            .change(.init(autoSwitchOn: false, cameraUIDs: [id], camera2UID: "", arrangement: nil))
        }
        if on.contains(uid) {
            guard let other = on.first(where: { $0 != uid }) else { return .cameraOff }
            return one(other)
        }
        switch on.count {
        case 0: return one(uid)
        case 1: return .change(.init(autoSwitchOn: false, cameraUIDs: [on[0]], camera2UID: uid,
                                     arrangement: state.arrangement ?? .sideBySide))
        default: return .full(capNote)
        }
    }

    // MARK: The look controls

    /// R81.4: a selected row offers the look controls (collapsed until opened); never with the camera off.
    static func showsLook(rowSelected: Bool, cameraOff: Bool) -> Bool { rowSelected && !cameraOff }

    /// The look is one setting, so with two cameras the controls say so.
    static func lookNote(selectedCount: Int) -> String? {
        selectedCount > 1 ? "Looks apply to every camera in the recording." : nil
    }

    static func headerValue(selectedNames: [String]) -> String {
        switch selectedNames.count {
        case 0: return "Off"
        case 1: return selectedNames[0]
        default: return "Two cameras"
        }
    }

    static let summary = "Pick the cameras in the recording. The Recording tile picks how they are laid out."
}
