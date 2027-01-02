//
//  CoordinatorController+RoomRecordingView.swift
//  Greenroom Rooms
//
//  What a room's recording shows: the seam for the recording panel. Read and set `roomRecordingMode` and
//  `roomAlwaysIncludeMe`; read `roomRecordingSentence` and `roomRecordingShown`. A change of any of them is told
//  through `objectWillChange`. Only the new interface (`RoomsSurface.isOn`) has it.
//

import Foundation

extension CoordinatorController {
    var roomRecordingMode: RoomRecordingMode {
        get { roomViewChoice.mode }
        set { setRoomView { $0.mode = newValue } }
    }

    var roomAlwaysIncludeMe: Bool {
        get { roomViewChoice.alwaysIncludeMe }
        set { setRoomView { $0.alwaysIncludeMe = newValue } }
    }

    /// The audience screen\u{2019}s layout, for a recording that follows it.
    var roomFollowedLayout: RoomOwnLayout? {
        get { roomViewChoice.followed }
        set { setRoomView { $0.followed = newValue } }
    }

    func takeRoomLayouts(_ layouts: [RoomOwnLayout]) { roomOwnLayouts = layouts }
    func setRoomLayoutDraft(_ draft: RoomOwnLayout?) { roomLayoutDraft = draft }

    /// The chat, the question put up and who is here, for an own layout\u{2019}s parts. Handed over as they are: nothing is filtered
    /// or drawn until a picture holds such a part (`RoomPanelFeed`).
    func setRoomPanels(chat: [RoomChatLine], question: RoomQuestionLine?, colours: RoomPersonColours, people: [RoomPanelPerson] = []) {
        guard RoomsSurface.isOn, roomIsOpen else { return }
        program?.setRoomPanels(chat: chat, question: question.map { .init(name: $0.asker, text: $0.text) }, colours: colours, people: people)
    }

    /// The own layout the audience screen shows; nil: nothing is made for it. The page puts it up as an `.own` slot of
    /// `RoomAudienceFeed`, at the page\u{2019}s size. `chat`: the lines that may be on that screen (nil: the recording\u{2019}s).
    /// `code`: the code to ask may be shown (off: no code is drawn). Call it again whenever either changes.
    func setAudienceLayout(_ layout: RoomOwnLayout?, chat: [RoomChatLine]? = nil, code: Bool = false, roomName: String = "") {
        let layout = RoomsSurface.isOn && roomIsOpen ? layout : nil
        var join: StageCards.Join?
        let service = QuestionsService.shared
        if code, layout?.audienceOnly == true, let id = service.code, let link = service.joinLink, let address = service.joinAddress {
            let had = program?.roomAudienceJoin
            join = .init(address: address, code: id, qrPNG: had?.code == id ? had?.qrPNG : QRCodeImage.pngData(link))
        }
        program?.setRoomAudience(layout, chat: chat, join: join, roomName: roomName)
    }

    /// The own layout in the audience screen\u{2019}s Next, drawn for its picture alone. Nil: nothing is wanted.
    func setRoomAudienceNext(_ layout: RoomOwnLayout?, chat: [RoomChatLine]? = nil, code: Bool = false,
                             roomName: String = "", page: CGSize = .zero) {
        guard let layout, RoomsSurface.isOn, roomIsOpen else { program?.audienceNext.set(nil); return }
        var join: StageCards.Join?
        let service = QuestionsService.shared
        if code, layout.audienceOnly, let id = service.code, let link = service.joinLink, let address = service.joinAddress {
            let had = program?.audienceNext.wanted?.join ?? program?.roomAudienceJoin
            join = .init(address: address, code: id, qrPNG: had?.code == id ? had?.qrPNG : QRCodeImage.pngData(link))
        }
        program?.audienceNext.set(.init(layout: layout, chat: chat, join: join, roomName: roomName, page: page))
    }

    /// An own layout the recording keeps as it was until Next is taken; nil: as saved.
    var roomHeldLayout: RoomOwnLayout? {
        get { roomViewChoice.held }
        set { setRoomView { $0.held = newValue } }
    }

    /// The open room\u{2019}s own layouts, which `.own` picks among. Set them before picking one.
    var roomOwnLayouts: [RoomOwnLayout] {
        get { roomViewChoice.layouts }
        set { setRoomView { $0.layouts = newValue } }
    }

    /// The layout editor\u{2019}s draft, drawn for the editor alone (`ProgramCompositor.addRoomDraftSink`); nil when it closes.
    var roomLayoutDraft: RoomOwnLayout? {
        get { roomViewChoice.draft }
        set { setRoomView { $0.draft = newValue } }
    }

    /// The layout in the Recording panel\u{2019}s Next, drawn for its picture alone.
    var roomRecordingNext: RoomRecordingMode? {
        get { roomViewChoice.next }
        set { setRoomView { $0.next = newValue } }
    }

    /// The recording has a layout of its own; your view stays Auto either way.
    var roomRecordingSeparate: Bool {
        get { roomViewChoice.separate }
        set { setRoomView { $0.separate = newValue } }
    }

    /// The recording\u{2019}s picture is not the one in the room.
    var roomRecordingDiffers: Bool { roomViewReport.differs }

    /// Why the picture is as it is ("Omar and Li are talking over Maya's screen"); empty with no room's picture.
    var roomRecordingSentence: String { roomViewReport.sentence }
    /// Who is in the picture, by the picture's ids (`SpeakerDwell.owner` for you).
    var roomRecordingShown: [UInt32] { roomViewReport.shown }

    /// A laptop\u{2019}s screen on the stage is named, and drawn in front of a guest\u{2019}s it was put up over; nil takes both off.
    func setRoomLaptop(_ name: String?, overGuest: Bool? = nil) {
        setRoomView {
            $0.laptop = name
            $0.laptopOverGuest = name != nil && (overGuest ?? $0.laptopOverGuest)
        }
    }

    private func setRoomView(_ change: (inout RoomViewChoice) -> Void) {
        var choice = roomViewChoice
        change(&choice)
        guard choice != roomViewChoice else { return }
        objectWillChange.send()
        roomViewChoice = choice
        applyRoomView()
    }

    /// Gives the program the choice. A room that closed leaves nothing for the next.
    func applyRoomView() {
        let inRoom = RoomsSurface.isOn && roomIsOpen
        program?.setOnePicture(roomPictureChoice)
        if !inRoom { roomViewChoice = RoomViewChoice(); roomViewReport = RoomViewReport(); applyRoomCutouts(RoomCutouts()); program?.setRoomAudience(nil, chat: nil, join: nil); program?.clearRoomPanels() }
        // In a call, whether you talk is read from your own microphone's level (`RoomTalking`).
        program?.setHostMic(inRoom && roomIsCall ? { [weak recorder] in
            recorder.map { ($0.micFlow()?.levelDB, $0.ownerMuted) }
        } : nil)
        program?.setRoomView(inRoom ? roomViewChoice.forProgram : nil) { [weak self] report in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.objectWillChange.send()
                    self.roomViewReport = report
                    self.applyRoomCutouts(report.cutouts)
                    if report.backToAuto { self.roomViewChoice.mode = .auto }
                }
            }
        }
    }

    /// A drawn layout\u{2019}s cutouts ask your cameras to find the person, only while one is drawn.
    private func applyRoomCutouts(_ cutouts: RoomCutouts) {
        guard cutouts != roomCutouts else { return }
        let first = cutouts.me != roomCutouts.me
        roomCutouts = cutouts
        secondCamera.setWantsPersonMask(cutouts.second || shapeWantsPersonMask)
        if first { requestShapeApply() }
    }
}
