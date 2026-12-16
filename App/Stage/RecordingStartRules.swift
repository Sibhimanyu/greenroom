//
//  RecordingStartRules.swift
//
//  ONE answer to two questions every surface used to work out for itself (docs/specs/studio-recording.md, R115):
//  "does the recording start by itself with the meeting?" and "what does it start on?". Home's Recording tile and
//  panel, Settings, the preview's words, the arranger, the start plan and the island's steps all read these, so a
//  tile cannot say "Recording off" while Start records anyway. Foundation only; the tests compile this file as it is.
//
//  Spec: studio-recording R115.1, R115.2
//

import Foundation

enum RecordingStartRules {

    // MARK: Does it start by itself?

    /// The Settings switch "Start recording with the meeting" decides it, whatever the Scenes switch says (Scenes only
    /// choose what the recording is made of, not whether there is one). A Record or Stage session has no meeting to start
    /// with: its Record press starts the take, so nothing starts by itself.
    static func startsWithMeeting(autoRecord: Bool, session: SessionMode) -> Bool {
        autoRecord && session == .meeting
    }

    // MARK: What does it start on?

    /// The scene the recording starts on: its id (a library scene, Share + camera, or the Record arrangement) and its name.
    struct Start: Equatable {
        var id: String
        var name: String
    }

    static let recordArrangementName = "your layout"

    /// The start of a recording as the director will make it (`ProgramDirector.startsOn`), or, with no program up, as it
    /// will make it when one is:
    /// - a Record or Stage session starts on its arrangement (R61), whatever the saved scene;
    /// - with Scenes off it starts on Share + camera, which is Me while nobody shares (R41.2, R60.8);
    /// - otherwise the starting scene, or Share + camera in its place while my screen is on (R80, R110): `followsMyShare`
    ///   is the director's answer to that, false with no program.
    static func start(session: SessionMode, scenesOn: Bool, startingSceneID: String, followsMyShare: Bool,
                      library: ShotLibrary) -> Start {
        if session.takesTheRecordPath { return Start(id: RecordArrangementRules.designID, name: recordArrangementName) }
        let id: String
        if !scenesOn || followsMyShare {
            id = ShotBuiltIns.shareCameraID
        } else {
            id = StartingScene.resolve(startingSceneID, library: library)
        }
        return Start(id: id, name: StartingScene.name(id, library: library))
    }
}
