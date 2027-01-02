//
//  LiveRoomStore+Model.swift
//  Greenroom Rooms
//
//  The open room read, made and published, and what the list shows.
//

import AppKit
import AVFoundation
import SwiftUI

extension LiveRoomStore {
    // MARK: Publish

    /// What was made, put on the screen: the bar while you share, the room's other windows, the close question.
    func publish(_ made: RoomModel) {
        // Only of the room that is there: nothing of one that has gone opens a window again.
        guard openID == made.room.id else { return }
        var next = shareKept.shown(made)
        let asked = RoomConfirmRules.kind(next.sheet)
        let fromBack = asked == .endRoom && next.closeFromBack
        // Back\u{2019}s question goes once there is nothing left to lose.
        if asked == .endRoom && !RoomConfirmRules.stillAsks(fromBack: fromBack, recording: next.isRecording || next.countdown != nil,
                                                            people: next.disconnectsRemote, meeting: next.meetingOpen,
                                                            unsaved: next.unsaved) {
            DispatchQueue.main.async { [weak self] in self?.actions.cancelSheet() }
        }
        next.confirm = confirms.follow(asked, fromBack: fromBack)
        if next.sheet?.asksOnTheBar == true && current?.sheet?.asksOnTheBar != true && !sharingBar.isBar { page = RoomStopArrival.page(from: page, coordinator: coordinator) }
        // A question to answer, or another page, is shown by the room. Stop is asked beside the bar.
        let share = sharingBar.follow(&next, asked: next.iAmSharing && isUp && !ending.holdsPage,
                                      needs: RoomSharing.needs(sheet: next.sheet.map { !$0.asksOnTheBar } ?? false || next.windowChooser != nil, page: page,
                                                                    phonePairing: phonePairing,
                                                                    question: deleteQuestion != nil),
                                      coordinator: coordinator)
        if let words = share.words {
            toast = RoomToast(text: words, button: "OK", passes: words == RoomSharing.lostWords)
            next.toast = toast
        }
        // Refused, or the permission or the picture is gone: the room stops asking for it.
        if share.stop {
            coordinator.stopRoomShare()
            next.iAmSharing = false
        }
        // By who can really see it, now the share has been followed.
        next.screenUnseen = next.iAmSharing && !screenViewers(next).any
        if next.screenUnseen, next.problem?.kind == .shareRefused { next.problem?.button = RoomShareStopWords.remove }
        // Over the screen's own place in your view; the whole of it when the program has not said where.
        next.screenFilled = sharingBar.cover.covered ? RoomScreenBox.shared.box ?? CGRect(x: 0, y: 0, width: 1, height: 1) : nil
        // One thing asks at a time: the card over the picture, the bar\u{2019}s, the web\u{2019}s and the island\u{2019}s.
        next.turn = island.turn(next)
        next.closedWarning = island.closedWarning
        // The helpers\u{2019} pages are told when the room changes, not on the next beat.
        if next != current { current = next; coordinator.roomShownChanged() }
        sharingBar.present(next, actions: actions, coordinator: coordinator, used: audience.audienceScreens)
        island.present(next, store: self)
        sharingBar.keepAwake(RoomAwake.wanted(open: openID != nil, someoneHere: coordinator.roomHasRemotePeople,
                                              sharing: next.iAmSharing || laptops.isShared,
                                              pictureOnAScreen: !audience.usedScreens.isEmpty))
        chat.present(next, actions: actions)
        peopleWindow.present(next, actions: actions)
        panelWindows.present(next, actions: actions)
        audience.present(next, actions: actions)
        recordingView.present(next, actions: actions)
        guardWindow()
    }

    /// In a call, someone drawn in the picture whose video does not come: the call's own video stands in.
    func noticeLateVideo() {
        guard coordinator.roomIsCall, isUp else { usesCallVideo = false; return }
        var waiting: Set<UInt32> = []
        if let program = coordinator.program {
            waiting = Set(program.peopleDemand(next: nil).onAir.map(\.id))
                .intersection(roster.filter(\.videoOn).map(\.id))
                .subtracting(program.peopleWithPictures())
        }
        usesCallVideo = lateVideo.isLate(waiting: waiting, now: ProcessInfo.processInfo.systemUptime)
    }

    // MARK: What the lists and Room settings show

    /// What Room settings shows of one room, open or not.
    func setupPage(_ room: SavedRoom) -> RoomSetupPage {
        readDevices()
        var page = RoomSetupRules.filled(coordinator.appLook, RoomModel.setupPage(room, cameras: coordinator.recordCameraSources(from: cameras).map { RoomDeviceChoice(id: $0.id, name: $0.name) },
                                   microphones: microphones.map { RoomDeviceChoice(id: $0.id, name: $0.name) },
                                   macMic: coordinator.micDeviceUID, macExtras: coordinator.extraMicUIDs,
                                   systemMic: MicrophoneTap.shownDefault.uid, main: room.id == openID ? coordinator.mainCameraUID : room.cameraUID ?? coordinator.mainCameraUID,
                                   herePhones: room.id == openID ? coordinator.roomHerePhoneChoices : [],
                                   speakers: LiveRoomDevices.shared.speakers))
        page.personal = personalRow(room)
        return page
    }

    func personalRow(_ room: SavedRoom) -> RoomPersonalRow? {
        let held = room.id == openID ? visit.state.linkHeld : nil
        return RoomSetupRules.personalRow(room, found: coordinator.roomPersonalLink,
                                          held: held.map(\.personal), fellBack: held?.fellBack == true,
                                          spaced: ZoomPersonalRoom.spaced)
    }

    func publishList() {
        var next = library.list
        next.hides = Self.notYet
        next.canMakeLinks = coordinator.roomZoomReady && NetworkPathWatch.shared.isOnline
        next.message = saying.listMessage
        next.closing = visit.life.words.map { words in
            visit.life.next.flatMap { library.room($0) }.map { "\(words) \($0.name) opens next." } ?? words
        }
        next.closingStuck = visit.life.stuck
        next.savedWords = listSaved?.words
        next.savedFailed = listSaved?.take.failed == true
        next.savedShowID = listSaved.flatMap { $0.take.failed && FileManager.default.fileExists(atPath: $0.file.path) ? $0.file.path : nil }
        next.deleted = library.deletedList()
        next.asked = Set(library.rooms.map(\.id).filter { !past.past($0).isEmpty })
        next.justDeleted = next.deleted.first { $0.id == visit.justDeleted }
        next.settingsOf = setup.listSettingsID.flatMap { library.room($0) }.map(setupPage)
        next.settingsPart = setup.listSettingsPart
        if next != list { list = next }
    }

    // MARK: The model

    /// Another microphone to offer: the Mac's own first.
    var otherMic: RoomDeviceChoice? {
        RoomModel.otherMic(microphones.map { RoomDeviceChoice(id: $0.id, name: $0.name) },
                           chosen: coordinator.micDeviceUID, system: MicrophoneTap.shownDefault.uid)
    }

    func readDevices() {
        cameras = LiveRoomDevices.shared.cameras
        microphones = LiveRoomDevices.shared.microphones
    }

    func readCall() {
        coordinator.followRoomPhones()
        guard coordinator.roomIsCall, coordinator.roomIsLive else { roster = []; waiting = []; return }
        roster = coordinator.zoomChatClient.meetingRoster().filter { !$0.isMyself }
        waiting = coordinator.zoomChatClient.waitingRoomNames()
    }

    /// One read: the engine and the services, then what only the store's own helpers hold.
    func screenFacts(_ room: SavedRoom) -> RoomScreenFacts {
        // First: it loads the account's keys, which the rest reads.
        let accountReady = coordinator.roomZoomReady
        var f = RoomScreenFacts.read(coordinator, guests: roster, waiting: waiting, cameras: cameras,
                                     microphones: microphones, engineCameraNeeded: room.cameraUID == nil,
                                     micBlocked: permissions.answers.micBlocked)
        f.accountReady = accountReady
        if recordingCardOpen { f.extraSounds = controls.extraSounds(coordinator, muted: !coordinator.roomMicIsOn) }
        if add != nil { f.helperPage = helpers.page(visit.state.helpers) }
        helpers.write(into: &f, visit.state.helpers)
        f.recordingsOpen = shelf.isListOpen
        f.recordings = roomRecordings
        f.savedFileExists = (saved?.file ?? visit.state.notSavedFile).map { FileManager.default.fileExists(atPath: $0.path) } == true
        return f
    }

    /// Read, make, keep what making changed, then what only the engine or a helper can write.
    func model(_ room: SavedRoom) -> RoomModel {
        // Asked for while the last one\u{2019}s take is still being saved, or a call still being added: the page says so.
        let waitsFor = visit.state.engineAsked || !coordinator.roomFacts.lastRoomBusy && !coordinator.isSavingRecording ? nil
            : "Finishing the last room first."

        controls.meter.card(recordingCardOpen, coordinator)
        // The service's list does not say which were asked during a take: noted as they come, before what closing
        // would lose is read.
        coordinator.roomQuestionsKept.follow(QuestionsService.shared.questions.map { ($0.id, $0.status == .new) },
                                             recording: coordinator.isRecording)
        if page == .roomSettings { readDevices() }
        var facts = screenFacts(room)
        if page == .roomSettings { facts.appLook = coordinator.appLook }
        var memory = RoomModelMemory(colours: RoomPersonColours.shared, shownHold: shownHold, cameraName: cameraName,
                                     trouble: trouble, battery: battery)
        var m = RoomModel.make(room, facts: facts, visit: visit.state, page: page, hides: Self.notYet, memory: &memory)
        // Kept at once: the one link's people, added below, take the colours after these.
        RoomPersonColours.shared = memory.colours
        (shownHold, cameraName, trouble, battery) = (memory.shownHold, memory.cameraName, memory.trouble, memory.battery)
        // Looked at again once the hold has run out, whether or not anything else changes.
        if !m.lingering.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + RoomShownHold.seconds + 0.05) { [weak self] in self?.sync() }
        }
        controls.write(into: &m, coordinator)
        LiveRoomDrawing.write(into: &m, coordinator)
        coordinator.writeOneLink(into: &m, linkCopied: linkCopied)
        if m.setupPage != nil { m.setupPage?.personal = personalRow(m.room) }
        var directIDs: [String: UInt32] = [:]
        for person in m.people where person.id.hasPrefix("direct:") {
            directIDs[person.id] = coordinator.oneLinkID(String(person.id.dropFirst("direct:".count)))
        }
        var door = self.door
        m.seatDirectGuests(directIDs, facts: facts, door: &door)
        self.door = door
        entrance.security(&m, facts: facts)
        entrance.comeStraightIn(&m, facts: facts)   // before the door is drawn anywhere
        entrance.lettingIn(&m)
        pickedHelpers(&m, facts: facts, room: room)
        entrance.waits(&m)   // once its people and their roles are all on it
        sayRunsOn(m, facts: facts)
        chat.write(into: &m)
        // Before the audience screen and the windows read the people and the lines.
        faces.emails = RoomFaceLoader.emails(facts.helperCode)
        faces.write(into: &m)
        m.hasPastQuestions = !past.past(room.id).isEmpty
        peopleWindow.write(into: &m)
        panelWindows.write(into: &m)
        recordingView.write(into: &m)
        let up = facts.isUp
        audience.write(into: &m, roomID: room.id, up: up)
        audience.write(reactions: reacting, into: &m, roomID: room.id)
        if up { m.audience?.laptop = visit.state.cable.panel; m.audience?.picking = visit.state.pickingDisplay }
        if up { m.setupPage?.displays = m.audience?.known }
        react(&m, facts: facts)
        if let waitsFor, visit.state.notice == nil {
            m.notice = RoomPictureNotice(kind: .opening, title: "Opening the room", text: waitsFor)
        }
        return m
    }

    /// Emoji and hands on the people as made. A hand going up is said by one card (HandNotice), over any app.
    private func react(_ m: inout RoomModel, facts: RoomScreenFacts) {
        let hands = facts.isCall ? facts.callGuests.filter(\.handUp).map { "zoom:\($0.id)" } : []
        reacting.write(into: &m, hands: hands, canLower: facts.canMuteCall)
    }
}
