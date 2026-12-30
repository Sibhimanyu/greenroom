// States no other render draws: a helper still joining, their card come back, the old code still working, the
// personal link's questions, the quit dialog and Undo. Long names, at the usual and the smallest window.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let long = "Priyadarshini Venkataraghavan-Krishnamurthy"
    let longRoom = "Quarterly all-hands rehearsal with the whole Chennai and Bengaluru teams"

    @MainActor func draw(_ name: String, _ state: String, _ change: @escaping (inout RoomModel) -> Void,
                         over: AnyView? = nil) {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let store = Changed(base: SampleRoomStore(state: state), change: change)
            let screen = ZStack {
                RoomsScreen(store: store).roomsMenuHost()
                if let over { over }
            }
            RoomsRender.write(AnyView(screen), size: size, dark: false,
                              to: out.appendingPathComponent(name + (size == RoomsLayout.window ? "" : "-small") + ".png"))
        }
    }

    let code = RoomHelperCode(code: "482913", link: "https://greenroom.example/join?code=482913",
                              changing: true,
                              removed: [RoomHelperBarred(person: "p9", name: long, email: "priya@example.com")])
    for (name, role) in [("old-code-moderator", RoomRole.moderator), ("old-code-operator", RoomRole.operatorRole)] {
        draw(name, "room-add-helper") { model in
            model.add?.panel = role == .operatorRole ? .operatorRole : .moderator
            model.add?.helper = RoomHelperPage(canRun: true, code: code)
        }
    }

    draw("joining-row", "see-you") { model in
        model.people.append(RoomPerson(id: "joining:1", name: long, tint: model.people[0].tint, pass: .crew,
                                       place: RoomHelperCodeRules.joining, micOn: false, cameraOn: false, menu: [.remove]))
    }

    for (name, who) in [("could-not", "Asha Rao"), ("could-not-long", long)] {
        draw(name, "room-remote-people") { model in
            model.knocks = [RoomKnock(id: "door:1:a", name: who, detail: RoomHelperCodeRules.couldNotLetIn,
                                      helper: RoomKnockHelper(want: .operatorRole, failed: true))]
        }
    }

    draw("undo", "room-hall-with-questions") { model in
        model.toast = RoomToast(text: "Marked answered.", button: "Undo", passes: true)
        model.knocks = []
    }

    // The audience screen\u{2019}s panel as tall as the smallest window leaves it, with a laptop to choose.
    let panel = SampleRoomStore(state: "room-on-your-own")
    if var model = panel.current {
        var audience = RoomAudience()
        audience.isOn = true
        audience.displays = [RoomAudienceDisplay(id: "1", name: "LG TV")]
        audience.displayID = "1"
        audience.offered = RoomAudiencePart.allCases
        audience.laptop = RoomLaptopPanel(rows: [
            RoomLaptopPanel.Row(slot: nil, title: "My Mac", detail: "LG TV, showing now", selected: true, needsChrome: false),
            RoomLaptopPanel.Row(slot: 1, title: "Maya\u{2019}s laptop", detail: "Needs Chrome or Edge", selected: false,
                                needsChrome: true)])
        model.audience = audience
        RoomsRender.write(AnyView(AudiencePanel(model: model, actions: panel.actions)), size: CGSize(width: 320, height: 470),
                          dark: false, to: out.appendingPathComponent("audience-small.png"))
    }

    let quit = RoomSessionRules.quitQuestion(recording: true, disconnects: [long, "Omar"], uploading: true)
    let quitAlone = RoomSessionRules.quitQuestion(recording: false, disconnects: [], uploading: false, meeting: true)
    let close = RoomSessionRules.closeWords(meeting: true, linkKept: true, recording: true,
                                            here: [long, "Omar", "Maya"])
    var questions: [(String, RoomPrompt)] = [
        ("quit", quit), ("quit-alone", quitAlone), ("close-long", RoomAskFirst.close(close)),
    ]
    for (name, q) in [("personal-unknown", RoomAskFirst.personalUnknown), ("personal-busy", RoomAskFirst.personalBusy),
                      ("personal-on", RoomAskFirst.personalLink(on: true, waits: true, opensStraight: true)),
                      ("remove-long", RoomAskFirst.remove(long, device: false))] {
        questions.append((name, q.prompt))
    }
    for (name, prompt) in questions {
        draw(name, "room-on-your-own", { _ in }, over: AnyView(RoomsDialog(prompt) { _ in }))
    }
}

/// The sample room with one thing changed.
@MainActor private final class Changed: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let base: SampleRoomStore
    let change: (inout RoomModel) -> Void
    init(base: SampleRoomStore, change: @escaping (inout RoomModel) -> Void) {
        self.base = base
        self.change = change
    }
    var rooms: [SavedRoom] { base.rooms }
    var current: RoomModel? {
        guard var model = base.current else { return nil }
        change(&model)
        return model
    }
    var actions: RoomActions { base.actions }
    func open(_ id: SavedRoom.ID) {}
    func close() {}
    var page: RoomsPage { base.page }
    var list: RoomsList { base.list }
    var roomRecordings: [RoomRecording] { base.roomRecordings }
    var recordings: [RoomRecording] { base.recordings }
    var watch: RoomWatch? { base.watch }
    var send: RoomSend? { base.send }
    var deleteQuestion: RoomDeleteQuestion? { base.deleteQuestion }
}
