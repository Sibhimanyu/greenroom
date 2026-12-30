//
//  LiveRoomStore+Areas.swift
//  Greenroom Rooms
//
//  What each area of the store is made with: the closures that join it to the others.
//

import AppKit
import SwiftUI

extension LiveRoomStore {
    func makeLaptops() -> RoomLaptops {
        let made = RoomLaptops(engine: coordinator, line: PresenterRTC.shared, visit: visit)
        made.redraw = { [weak self] in self?.sync() }
        made.say = { [weak self] in self?.saying.say($0) }
        made.sayBriefly = { [weak self] in self?.saying.sayBriefly($0) }
        made.youPicked = { [weak self] in self?.sharingBar.youStopped() }
        made.screen = { [weak self] in self?.current?.audience }
        made.holdMyScreen = { [weak self] in self?.audience.laptop(holdsMyScreen: $0, showsChat: $1) }
        made.cardsOnLaptop = { [weak self] in self?.audience.laptopDraws = $0 }
        made.pictureOnLaptop = { [weak self] in self?.audience.laptopPicture = $0 }
        made.turnOnMyScreen = { [weak self] in self?.audience.actions.turnOn($0) }
        made.turnOffMyScreen = { [weak self] in self?.audience.actions.turnOff() }
        return made
    }

    func makeEntrance() -> RoomEntrance {
        let made = RoomEntrance(engine: coordinator, visit: visit)
        made.redraw = { [weak self] in self?.sync() }
        made.shown = { [weak self] in self?.current }
        made.accountReady = { [weak self] in self?.coordinator.roomZoomReady ?? false }
        made.online = { NetworkPathWatch.shared.isOnline }
        made.copy = { [weak self] in self?.put($0) }
        made.showAddPage = { [weak self] in self?.panels.clearTheRoom() }
        made.ask = { [weak self] in self?.panels.ask($0, then: $1) }
        made.readCall = { [weak self] in self?.readCall() }
        made.openChat = { [weak self] in self?.actions.chooseTab(.chat) }
        made.showPairing = { [weak self] in
            self?.page = .room
            self?.phonePairing = true
            self?.sync()
        }
        made.presentLink = { [weak self] in
            guard let self, case .code(let code, _) = self.laptopInvite else { return nil }
            return QuestionsRules.presentLink(teamCode: code)
        }
        made.writeTo = { [weak self] in self?.chat.writeTo($0) }
        made.tell = { [weak self] in self?.chat.tellPrivately($1, to: $0) ?? false }
        made.tellPage = { [weak self] crew, text in
            self?.helpers.talk.send(text, to: "crew:" + crew) { [weak self] why in self?.saying.sayBriefly(why) }
        }
        made.laptop = { [weak self] in self?.laptops.act($0, $1) }
        made.sayBriefly = { [weak self] in self?.saying.sayBriefly($0) }
        // The Recording layout panel comes up with it, in place of what was open, so Auto is one press away.
        made.showOnly = { [weak self] id in
            self?.actions.showRecordingLayout(in: self?.current)
            self?.recordingView.showOnly(id)
        }
        return made
    }

    func makePanels() -> RoomPanels {
        let made = RoomPanels(engine: coordinator, visit: visit, entrance: entrance)
        made.redraw = { [weak self] in self?.sync() }
        made.shown = { [weak self] in self?.current }
        made.page = { [weak self] in self?.page ?? .rooms }
        made.turnToRoom = { [weak self] in self?.page = .room }
        made.showSettings = { [weak self] in self?.show(.roomSettings) }
        made.questionWillChange = { [weak self] in self?.objectWillChange.send() }
        made.signOut = { AccountStore.shared.signOut() }
        made.hideList = { [weak self] in self?.shelf.hideList() }
        made.closeAudienceCard = { [weak self] in self?.audience.closeCard() }
        made.openAudienceFromMore = { [weak self] in self?.audience.openFromMore() }
        made.putAwayLayout = { [weak self] in self?.recordingView.putAway() }
        made.layoutWantsForward = { [weak self] onRoom in
            self.map { $0.recordingView.wantsForward($0.current, onRoom: onRoom) } ?? false
        }
        made.bringLayoutForward = { [weak self] in self?.recordingView.bringForward(self?.current) }
        made.layoutSawDoor = { [weak self] in self?.recordingView.sawDoor(self?.current) }
        return made
    }

    func makeCloser() -> RoomClosing {
        let made = RoomClosing(engine: coordinator, visit: visit, panels: panels)
        made.redraw = { [weak self] in self?.sync() }
        made.shown = { [weak self] in self?.current }
        made.turnToRoom = { [weak self] in self?.turnToRoom() }
        made.showRoom = { [weak self] in self?.show(.room) }
        made.showList = { [weak self] in self?.show(.rooms) }
        made.closeAudienceCard = { [weak self] in self?.audience.closeCard() }
        made.youStopped = { [weak self] in self?.sharingBar.youStopped() }
        made.leaveRunning = { [weak self] in self?.leaveRunning() }
        made.backOnScreen = { [weak self] in self?.bringRoomForward() }
        made.left = { [weak self] in self?.ending.didLeave() }
        made.ending = { [weak self] in self?.ending.close($0) }
        made.leaving = { [weak self] in self?.ending.willLeave($0) }
        made.ask = { title, text, choices in
            let picked = RoomAskFirst.closeWindow(title: title, text: text, choices: choices).run()
            return choices.indices.contains(picked) ? choices[picked] : .stay
        }
        made.guardWindow = { [weak self] in self?.guardWindow() }
        return made
    }

    func makeLists() -> RoomListPresses {
        let made = RoomListPresses(engine: coordinator, visit: visit)
        made.open = { [weak self] in self?.open($0) }
        made.close = { [weak self] in self?.closer.close() }
        made.redraw = { [weak self] in self?.sync() }
        made.publishList = { [weak self] in self?.publishList() }
        made.turnToRoom = { [weak self] in self?.page = .room }
        made.files = { room in
            // Wherever its recordings were saved: the folder may have been changed since.
            room.sessionIDs.flatMap { name in
                AppIdentity.allRecordingsFolders.flatMap {
                    RoomRecordingFolder.recordings(in: $0.appendingPathComponent(name))
                }
            }
        }
        made.watched = { [weak self] in self?.shelf.watched($0) ?? RoomStillWatched() }
        made.stopSharing = { [weak self] in self?.shelf.stopSharing($0, thenDelete: $1) }
        made.ask = { [weak self] in self?.panels.ask($0, then: $1) }
        made.andStop = { [weak self] in self?.panels.andStop($0) }
        return made
    }

    func makeSetup() -> RoomSetupPresses {
        let made = RoomSetupPresses(engine: coordinator, visit: visit, list: lists)
        made.page = { [weak self] in self?.page ?? .rooms }
        made.open = { [weak self] in self?.open($0) }
        made.showRoomSettings = { [weak self] in self?.actions.showRoomSettings() }
        made.publishList = { [weak self] in self?.publishList() }
        made.redraw = { [weak self] in self?.sync() }
        made.ask = { [weak self] in self?.panels.ask($0, then: $1) }
        made.apply = { [weak self] setup, swapped in
            self?.audience.apply(setup, swapped: swapped)
        }
        made.takeQuestions = { [weak self] in self?.panels.takeQuestions($0) }; made.offer = { [weak self] in self?.saying.offer($0, button: $1, run: $2) }
        made.applyRecording = { [weak self] in self?.recordingView.restore($0) }
        return made
    }

    func makeBar() -> RoomBarPresses {
        let made = RoomBarPresses(engine: coordinator, visit: visit)
        made.redraw = { [weak self] in self?.sync() }
        made.micBlocked = { RoomAccessAnswers.fromMacOS().micBlocked }
        made.openMicSettings = { Self.openMicSettings() }
        made.turnCameraOn = { [weak self] in self?.cameraAccess.turnCameraOn() }
        made.saveClip = { [weak self] minutes in
            guard let coordinator = self?.coordinator, RoomClipRules.lengths.contains(minutes) else { return }
            // Of a recording, or of the last minutes the room keeps. With neither, nothing is saved.
            guard coordinator.roomClipAvailability.available else {
                self?.saying.sayBriefly(RoomClipRules.nothingKept)
                self?.sync()
                return
            }
            Task { [weak self] in
                switch await coordinator.clip(minutes: minutes) {
                case .marked: return  // said by `clipSaid`, which the shortcuts reach too
                case .notReady: self?.saying.sayBriefly(RoomClipRules.notReady)
                case .noSession, .bufferOff: self?.saying.sayBriefly(RoomClipRules.nothingKept)
                case .keptLast(let seconds): self?.saying.sayBriefly(RoomClipRules.kept(seconds: seconds))
                case .cutFromBuffer(let label): self?.saying.sayBriefly(RoomClipRules.saved(seconds: RoomClipRules.seconds(label: label)))
                case .failed, .keptWholeBuffer: self?.saying.sayBriefly(RoomClipRules.notSaved)
                }
                self?.sync()
            }
        }
        RoomQuiet.onScreen = { [weak self] in
            guard let self else { return false }
            return RoomQuiet.seen(open: self.openID != nil,
                                  barCards: self.sharingBar.isBar ? self.sharingBar.showsCards : nil,
                                  windowLooked: NSApp.isActive && MainWindow.current.map { $0.isVisible && !$0.isMiniaturized } == true)
        }
        coordinator.clipSaid = { [weak self] label in
            self?.saying.sayBriefly(RoomClipRules.saved(seconds: RoomClipRules.seconds(label: label)))
            self?.sync()
        }
        made.screenAllowed = { StageCompositor.screenRecordingGranted }
        made.screenRefused = { RoomToast(text: RoomScreenRefusal.words, button: RoomScreenRefusal.button) }
        made.forgetLaptops = { [weak self] in self?.laptops.forget() }
        made.youStopped = { [weak self] in self?.sharingBar.youStopped() }
        made.fold = { [weak self] in self?.sharingBar.fold() }
        made.unfold = { [weak self] in self?.sharingBar.openRoom() }
        return made
    }

    func makeSaying() -> RoomSaying {
        let made = RoomSaying(engine: coordinator, visit: visit)
        visit.life.own(made)
        made.redraw = { [weak self] in self?.sync() }
        made.publishList = { [weak self] in self?.publishList() }
        made.shown = { [weak self] in self?.current }
        made.presses = { [weak self] in self?.actions ?? RoomActions() }
        made.openCameraSettings = {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
            NSWorkspace.shared.open(url)
        }
        made.openMicSettings = { Self.openMicSettings() }
        made.recordInDocuments = { [weak self] in self?.taking.recordInDocuments() }
        made.joinGuests = { [weak self] in self?.entrance.joinGuests() }
        made.otherMic = { [weak self] in self?.otherMic }
        made.micIsThere = { [weak self] uid in self?.microphones.contains { $0.id == uid } == true }
        made.startEngine = { [weak self] in self?.cameraAccess.startEngine() }
        made.tryCameraAgain = { [weak self] in self?.cameraAccess.tryCameraAgain() }
        made.carryOnWithoutCamera = { [weak self] in self?.cameraAccess.carryOnWithoutCamera() }
        made.swapScreens = { [weak self] in self?.audience.swap() }
        return made
    }

    func makeAudience() -> LiveRoomAudience {
        let made = LiveRoomAudience(coordinator: coordinator)
        visit.life.own(made)
        made.setup = { [weak self] in self?.library.room($0)?.setup ?? RoomSetup() }
        made.keep = { [weak self] id, change in self?.library.keep(id, change) }
        made.talking = { [weak self] in
            Set((self?.roster.filter(\.isTalking) ?? []).map { "zoom:\($0.id)" }).union(self?.coordinator.oneLinkTalking ?? [])
        }
        made.changed = { [weak self] in self?.sync() }
        made.say = { [weak self] in self?.toast = RoomToast(text: $0, button: "OK") }
        made.shownSecond = { [weak self] pieces in
            guard let actions = self?.actions else { return }
            if pieces.contains(.chat) && self?.current?.chatPanel.isOut == true { actions.chatBringBack() }
            if pieces.contains(.recording) && self?.current?.isOut(.recording) == true { actions.recordingPanelBringBack() }
        }
        return made
    }

    /// Guests are invited by email with the room's own link.
    func makeGuestMail() -> LiveRoomGuestMail {
        let made = LiveRoomGuestMail()
        made.read = { [weak self] role in
            guard let self, let id = self.openID, let room = self.library.room(id) else { return nil }
            if role == .presenter {
                var link = ""
                if case .code(let code, _) = self.laptopInvite { link = QuestionsRules.presentLink(teamCode: code) }
                return (room.name, link, self.visit.state.presenterMail)
            }
            // A row can still be removed after the call has gone.
            return (room.name, self.current?.joinLink ?? room.ownLink ?? self.visit.state.linkInForce(room)?.joinURL ?? "", self.visit.state.guestMail)
        }
        made.write = { [weak self] state in
            if state.role == .presenter { self?.visit.state.presenterMail = state }
            else { self?.visit.state.guestMail = state }
        }
        made.changed = { [weak self] in self?.change {} }
        return made
    }
}
