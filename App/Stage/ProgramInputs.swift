//
//  ProgramInputs.swift
//  Greenroom
//
//  THE one snapshot of everything the program director follows (docs/specs/studio-recording.md, R123): the mode, whether a
//  meeting is live, the Scenes switch, the starting scene, the library, Record mode's arrangement and combination, the host's
//  own slide, "In my video", and the Room (who is here, speaking and sharing; my camera, my screen, the corner and width).
//  The coordinator builds it in ONE place, on the 0.5 s tick and at once when any input changes; the director compares the
//  old snapshot with the new itself. The program's configuration reads the same value.
//
//  Foundation only (with Room and the rules it names); the tests compile this file as it is.
//
import Foundation

struct ProgramInputs: Equatable {
    var mode: SessionMode = .meeting
    /// A meeting is live (its start task or its picture): the starting scene no longer follows the settings.
    var meetingLive = false
    var scenesOn = true
    var startingSceneID = StartingScene.fallbackID
    var library = ShotLibrary()
    var arrangement = RecordArrangement()
    var combo = RecordCombo(twoCameras: false, screen: false)
    /// stage-mode S17: on the Stage the picture is this design (the layout of what is on stage, with the host's changes);
    /// nil outside it, where `arrangement` and `combo` decide.
    var stageLayout: ShotDesign?
    /// R120: the meeting's video is the scene (In my video) and a screen is chosen.
    var screenInMyVideo = false
    var room = Room()
}
