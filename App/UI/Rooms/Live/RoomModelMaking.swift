//
//  RoomModelMaking.swift
//  Greenroom Rooms
//
//  The open room's screen: the room, what was read (`RoomScreenFacts`) and the visit, in; a `RoomModel`, out.
//  No engine, no service, no clock. The store adds what only its own helpers hold: the drawing tools, the one
//  link's guests, the chat, the windows that are out and the audience screen.
//

import Foundation

/// What is remembered from one making to the next. Copies go in; the store keeps what they come to.
struct RoomModelMemory {
    var colours = RoomPersonColours()
    var shownHold = RoomShownHold()
    var cameraName = (id: "", name: "")
    var trouble = RoomTrouble()
    var battery = RoomBattery()
}

extension RoomModel {
    static func make(_ room: SavedRoom, facts: RoomScreenFacts, visit: RoomVisitState, page: RoomsPage,
                     hides: Set<RoomExtra>, memory: inout RoomModelMemory) -> RoomModel {
        var m = RoomModel(room: room)
        let up = facts.isUp
        m.phase = up ? (facts.isRecording ? .live : .open) : .opening
        m.hides = hides
        m.people = people(facts, shownHold: memory.shownHold, colours: &memory.colours)
        m.addSecondCamera(facts)
        m.callMutable = facts.canMuteCall
        m.writeBar(facts, visit: visit)
        m.keepsClips = facts.keepsClips

        m.room.audienceScreen = nil
        if page == .roomSettings { m.setupPage = RoomSetupRules.filled(facts.appLook, setupPage(m.room, cameras: facts.cameras, microphones: facts.microphones,
                                                              awayPhones: facts.phones.filter { !$0.connected }
                                                                  .map { RoomDeviceChoice(id: $0.uid, name: $0.name) },
                                                              main: facts.mainCameraID, herePhones: facts.herePhones,
                                                              speakers: facts.speakers)) }
        m.setupPage?.videoSmall = facts.callVideoSmall
        m.setupPage?.secondCamera.isBusy = m.secondCamera.isBusy
        m.setupPage?.secondCamera.isReturning = m.secondCamera.isReturning
        m.tab = visit.tab
        m.cardOpen = visit.cardOpen
        m.setupAsk = visit.setupAsk
        m.personOpen = visit.person
        m.recordingsOpen = facts.recordingsOpen
        m.writeTake(facts, visit: visit)
        m.laptopAsking = visit.laptopShows.question(behind: visit.cable.asking)?.name
        m.cableAsking = visit.cable.asking

        // The room's own link shows at once, before the meeting is up.
        let link = facts.meetingLink
            ?? (facts.isCall || visit.guests.expectsACall ? visit.linkInForce(room)?.joinURL : nil)
        // With a link of its own, that is the one given out, wherever one is shown.
        m.joinLink = link.map { room.ownLink ?? $0 }
        m.writeAdd(facts, visit: visit, link: m.joinLink)
        // Step 9: questions, a laptop and help work with guests too.
        m.writeQuestions(facts)
        m.askDraft = visit.askDraft
        m.pictureBlurry = visit.blurry
        m.writeShown(facts, hold: &memory.shownHold)
        m.writeDoor(facts, visit: visit)
        m.helperNotes = visit.helpers.notesForYou.waiting

        if let notice = visit.notice {
            m.notice = notice
        } else if !up {
            m.notice = RoomPictureNotice(kind: .opening, title: "Opening the room", text: room.withoutCamera ? "Without a camera." : "Starting your camera.")
        }
        let troubles = troubleFacts(room, facts, camera: &memory.cameraName)
        let said = memory.trouble.problems(troubles)
        (m.problem, m.otherWarnings) = problemLines(room, facts, guests: visit.guests, guestsWhy: visit.guestsWhy,
                                                    trouble: said, putAway: memory.trouble.putAway,
                                                    battery: &memory.battery, ended: facts.callEnd)
        m.callEnding = visit.callWarning.notice(others: !facts.callGuests.isEmpty, link: m.joinLink,
                                                chatOff: facts.callChatOff, copied: visit.linkCopied)
        m.callOnAgain = visit.callAgain && facts.isCall && facts.callGuests.isEmpty && facts.directCount == 0
        m.callStatus = RoomCallStatus.make(room, facts: facts, visit: visit, link: m.joinLink)
        m.notSaved = visit.notSaved
        m.justSaved = visit.saved.map { kept in
            var take = kept.take
            take.problem = facts.savedFileExists
                ? facts.recordings.first { $0.id == take.id }?.problem : .missing
            take.canEdit = facts.hasEditor
            return take
        } ?? visit.notSavedFile.map { file in
            RoomSavedTake(seconds: 0, problem: facts.savedFileExists ? .damaged : .missing, title: RoomShownRules.notSavedTitle,
                          line: RoomShownRules.notSavedLine, id: file.path, failed: true)
        }
        m.waitingQuestions = facts.waitingQuestions
        m.toast = visit.toast
        (m.toastsSaid, m.lastToast) = (visit.toastsSaid, visit.lastToast)
        m.menuOpen = visit.menuOpen
        (m.reactionsCardOpen, m.reactCardOpen) = (visit.reactionsCardOpen, visit.reactCardOpen)
        m.writeSheet(facts, closeAsked: visit.closeAsked)
        m.closeFromBack = visit.closeAsked && visit.closeFromBack
        return m
    }
}
