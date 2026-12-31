// Worker C: the people panel, where the room puts it: below the title bar, at the right. Owned by worker C.
import SwiftUI

MainActor.assumeIsolated {
    RoomsRender.run(["room-on-your-own", "room-remote-people", "room-add-people", "room-hall-with-questions",
                     "trouble-no-account", "room-chat", "room-feedback", "room-add-guest",
                     "room-add-helper", "room-add-guest-getting", "room-nobody-yet", "room-questions-before-recording", "see-you"]) { store in
        guard let model = store.current else { return AnyView(Text("no room")) }
        return AnyView(GeometryReader { geo in
            VStack(spacing: 0) {
                RoomTitleBar(model: model, actions: store.actions)
                HStack {
                    Spacer()
                    PeoplePanel(model: model, actions: store.actions)
                        .frame(width: RoomsLayout.panelMax, height: geo.size.height - 88)
                }
                .padding(.horizontal, RoomsLayout.edge)
                Spacer(minLength: 0)
            }
        })
    }

    if (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").isEmpty
        || (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").contains("room-add-helper") { helperPage() }
    if (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").isEmpty
        || (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").contains("room-questions-before-recording") { questionsOpenEarly() }
}

/// Someone to help, by email (day 9): the states the sample store has no name for.
@MainActor func helperPage() {
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let store = SampleRoomStore(state: "room-add-helper")
    guard let model = store.current else { return }
    let invited = RoomHelperRules.rows(SampleData.helpers)
    let typed = "maya@example.com"
    let states: [(String, (inout RoomHelperPage) -> Void)] = [
        ("invited", { $0.rows = invited }),
        ("not-emailed", {
            $0.rows = RoomHelperRules.rows([RoomHelperInvite(
                id: "h3", email: typed, notEmailed: true, link: "https://example.com/i/abc")])
        }),
        ("bad-address", { $0.draft = "maya@example"; $0.problem = "maya@example is not an email address." }),
        ("signed-out", { $0.signedOut = RoomPeopleRules.crewSignedOut }),
    ]
    for (name, change) in states {
        var changed = model
        if var add = changed.add { change(&add.helper); changed.add = add }
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            for dark in [false, true] {
                let file = "helper-" + name + (dark ? "-dark" : "") + (size == RoomsLayout.window ? "" : "-small")
                RoomsRender.write(AnyView(GeometryReader { geo in
                    VStack(spacing: 0) {
                        RoomTitleBar(model: changed, actions: store.actions)
                        HStack {
                            Spacer()
                            PeoplePanel(model: changed, actions: store.actions)
                                .frame(width: RoomsLayout.panelMax, height: geo.size.height - 88)
                        }
                        .padding(.horizontal, RoomsLayout.edge)
                        Spacer(minLength: 0)
                    }
                }), size: size, dark: dark, to: out.appendingPathComponent(file + ".png"))
            }
        }
    }
}

/// Questions taken before anything records (day 16): none yet, some, and switched off.
@MainActor func questionsOpenEarly() {
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let store = SampleRoomStore(state: "room-questions-before-recording")
    guard var model = store.current, let hall = SampleRoomStore(state: "room-hall-with-questions").current else { return }
    model.questionsAnytime = true
    model.questionsTaken = true
    model.code = hall.code
    model.questionsNote = RoomPeopleRules.askLine(address: "greenroom.example/ask", code: hall.code)
    var some = model
    some.questions = hall.questions
    model.questions = []
    var off = model
    off.room.questionsOn = false
    off.questionsTaken = false
    var clash = some
    clash.questionsClash = "Meera just showed another question. Press Show again to put yours up."
    var long = some
    long.questions = [
        RoomQuestionLine(id: "l1", text: String(repeating: "How do we keep the hall quiet while the recording runs? ", count: 5),
                         asker: "A rather long name of forty characters ok", votes: 31, isOnScreen: true),
        RoomQuestionLine(id: "l2", text: "\u{0BB5}\u{0BA3}\u{0B95}\u{0BCD}\u{0B95}\u{0BAE}\u{0BCD}, \u{8BF7}\u{95EE}\u{5F55}\u{97F3}\u{5728}\u{54EA}\u{91CC}? \u{0645}\u{062A}\u{0649} \u{0646}\u{0628}\u{062F}\u{0623}\u{061F}",
                         asker: "someone", votes: 2),
        RoomQuestionLine(id: "l3", text: "Aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", asker: "R", votes: 0),
    ]
    var many = some
    many.questions = (1...200).map { RoomQuestionLine(id: "m\($0)", text: "Question number \($0)", asker: "someone", votes: 200 - $0) }
    for (name, state) in [("empty", model), ("some", some), ("off", off), ("clash", clash), ("long", long), ("many", many)] {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            for dark in [false, true] {
                let file = "questions-early-" + name + (dark ? "-dark" : "") + (size == RoomsLayout.window ? "" : "-small")
                RoomsRender.write(AnyView(GeometryReader { geo in
                    VStack(spacing: 0) {
                        RoomTitleBar(model: state, actions: store.actions)
                        HStack {
                            Spacer()
                            PeoplePanel(model: state, actions: store.actions)
                                .frame(width: RoomsLayout.panelMax, height: geo.size.height - 88)
                        }
                        .padding(.horizontal, RoomsLayout.edge)
                        Spacer(minLength: 0)
                    }
                }), size: size, dark: dark, to: out.appendingPathComponent(file + ".png"))
            }
        }
    }
}
