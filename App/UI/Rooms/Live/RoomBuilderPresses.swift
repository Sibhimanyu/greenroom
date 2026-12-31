//
//  RoomBuilderPresses.swift
//  Greenroom Rooms
//
//  "Describe it": makes the room and does its choices as one, through `RoomChanger`. Part of
//  `RoomSetupPresses`. Foundation only, so the tests drive it with a fake.
//

import Foundation

/// The cameras and microphones there are now, for a room that is not made yet.
struct RoomBuilderDevices {
    var cameras: [RoomDeviceChoice] = []
    var mics: [RoomDeviceChoice] = []
    var mainMic: String? = nil
    var displays: [RoomSpokenDisplay] = []
}

@MainActor protocol RoomBuilderDeviceSource: AnyObject {
    var roomBuilderDevices: RoomBuilderDevices { get }
}

extension RoomSetupPresses {
    func wireBuilder(_ a: inout RoomActions) {
        a.setup.make = { [weak self] name, changes in
            guard let self, self.visit.openID == nil else { return }
            let room = self.visit.library.add(name: name)
            self.changer.make(changes, in: room.id)
            self.publishList()
            self.open(room.id)
        }
        // The page has asked whatever takes something away.
        a.setup.saveChanges = { [weak self] id, changes in self?.changer.make(changes, in: id, confirmed: true)?.mark }
        a.setup.canUndo = { [weak self] in self?.changer.canUndo($0) == true }
        a.setup.undoChanges = { [weak self] mark in
            guard let self else { return }
            guard let question = self.changer.undo(mark)?.needsYes else { return }
            self.ask(question) { [weak self] in self?.changer.undo(mark, confirmed: true) }
            self.redraw()
        }
        a.setup.questionsLost = { [weak self] in self?.engine.roomQuestionsLostIfOff ?? 0 }
        a.setup.builderFacts = { [weak self] in
            var facts = RoomChangeFacts.forBuilder()
            guard let self else { return facts }
            facts.questionsReason = self.engine.roomQuestionsReason
            facts.guestsCanWork = self.engine.roomGuestsCanWork
            facts.appCountdown = self.engine.appCountdown
            facts.appBackground = self.engine.appBackground
            facts.ownPicture = self.engine.ownBackgroundPicture
            facts.personalLink = self.engine.roomPersonalLink
            facts.linkWaits = self.engine.roomLinkInUse
            facts.extraMics = self.engine.extraMicUIDs
            facts.firstCamera = self.engine.mainCameraUID
            if let devices = (self.engine as? RoomBuilderDeviceSource)?.roomBuilderDevices {
                facts.cameras = devices.cameras
                facts.displays = devices.displays
                facts.mics = devices.mics
                // The Mac\u{2019}s main one is not one to record beside itself.
                facts.alsoMics = devices.mics.filter { $0.id != devices.mainMic }
            }
            return facts
        }
        a.setup.keepsDraft = { [weak self] in self.map { $0.visit.draft || $0.visit.state.unsavedBuilder } ?? false }
        a.setup.layoutDiscarded = { [weak self] in
            defer { self?.visit.layoutDiscarded = false }
            return self?.visit.layoutDiscarded == true
        }
        a.unsaved = { [weak self] place, on in
            switch place {
            case .layout:
                // With no room open it is nobody\u{2019}s visit: kept across them.
                self?.visit.draftLayout = on && self?.visit.openID == nil
                self?.visit.state.unsavedLayout = on && self?.visit.openID != nil
            case .builder: self?.visit.state.unsavedBuilder = on
            case .draft: self?.visit.draft = on
            // The builder\u{2019}s editor is no visit\u{2019}s, even with a room open.
            case .builderLayout: self?.visit.draftLayout = on
            }
        }
    }
}
