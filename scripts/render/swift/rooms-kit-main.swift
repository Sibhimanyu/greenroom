// Every Kit piece on one sheet, light and dark, with a button that cannot be used (App/ButtonReasons.swift's
// rule) and the sample pictures beside it on a second sheet.
import SwiftUI

struct KitSheet: View {
    let store = SampleRoomStore(state: "room-hall-with-questions")
    @State private var name = ""

    var body: some View {
        let model = store.current!
        let actions = store.actions
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            RoomsHomeBar(page: .rooms, actions: actions)
            HStack(alignment: .top, spacing: RoomsSpace.x6) {
                VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                    HStack {
                        MainButton("Open", size: .big) {}
                        MainButton("Add people", icon: RoomsSymbol.plus) {}
                        MainButton("Let in", size: .small) {}
                    }
                    HStack {
                        QuietButton("Invite", size: .big) {}
                        QuietButton("Delete room", destructive: true) {}
                        QuietButton("Take down", size: .small) {}
                        RoomsLinkButton("Put it in a room") {}
                    }
                    HStack {
                        QuietButton("Unavailable", unavailable: "Connect an account first.") {}
                        TitleButton(title: "Fold", icon: RoomsSymbol.fold, spoken: "Fold") {}
                        RoomsBarIconButton(icon: RoomsSymbol.clip, label: "Save a clip") {}
                        RoomsBarIconButton(icon: RoomsSymbol.pause, label: "Pause", isOn: true) {}
                        RoomsMark()
                    }
                    HStack {
                        ForEach(model.people) { PersonSquare($0) }
                        PersonSquare(count: 42)
                        ForEach(RoomTint.allCases, id: \.self) { PersonSquare(name: $0.spokenName, tint: $0) }
                    }
                    SwitchRow(title: "Can run the show", detail: "Change layouts, record and stop", isOn: false) {}
                    SwitchRow(title: "Record when the room opens", isOn: true) {}
                    RoomsField(placeholder: "Name or email", text: $name)
                    RoomsBox(title: "Omar wants to come in", text: "From your invite link") {
                        HStack { MainButton("Let in", size: .small) {}; QuietButton("Not now", size: .small) {} }
                    }
                }
                .frame(width: 380)
                VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                    VStack(spacing: 0) {
                        RoomCardHeader(tabs: model.tabs, chosen: .questions, onClose: {})
                        RoomCardHeader(title: "Add people", onClose: {})
                    }
                    .roomsPanel()
                    RoomsChoiceRow(title: "A guest", detail: "Talks, shows their camera or shares a screen.", isChosen: true) {}
                    RoomsChoiceRow(title: "Someone to help", detail: "Picks questions and leaves feedback.") {}
                    SampleCodeSquare(side: 100).padding(8).background(Brand.paper, in: RoundedRectangle(cornerRadius: 8))
                }
                .frame(width: 280)
                VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                    RoomsDialogCard(RoomAskFirst.close(RoomCloseWords(title: "Close Office catch-up?",
                                                                      text: "The room keeps its setup for next time.",
                                                                      button: "Close room"))) { _ in }
                        .scaleEffect(0.8, anchor: .topLeading)
                        .frame(height: 190, alignment: .topLeading)
                    RoomsPictureMessage(icon: RoomsSymbol.camera, title: "Waiting for Maya to share", text: "Maya is in. They press Share screen on their laptop.", button: "Show my camera for now")
                        .frame(height: 190)
                        .background(Brand.quietDeep, in: RoundedRectangle(cornerRadius: RoomsCorner.panel))
                    RoomsShortMessage(text: "This room will remember the audience screen.", button: "Only today") {}
                        .scaleEffect(0.8, anchor: .leading)
                }
                .frame(width: 440)
            }
            .padding(.horizontal, RoomsSpace.x5)
            Spacer(minLength: 0)
        }
    }
}

struct PictureSheet: View {
    var body: some View {
        let names = ["room-on-your-own", "room-hall-with-questions", "see-recording", "see-remote-people",
                     "room-code-only", "room-everyone", "room-remote-people", "see-audience-screen"]
        let stores = names.map { SampleRoomStore(state: $0) }
        VStack(spacing: RoomsSpace.x2) {
            ForEach(0..<4, id: \.self) { row in
                HStack(spacing: RoomsSpace.x2) {
                    ForEach(0..<2, id: \.self) { column in
                        let model = stores[row * 2 + column].current!
                        SamplePicture(model: model).frame(width: 290, height: 163)
                    }
                    ForEach([RoomStill.hall, .person, .you, .slide], id: \.self) { still in
                        SampleStill(still: still).frame(width: 130, height: 76).clipped().opacity(row == 0 ? 1 : 0)
                    }
                }
            }
        }
    }
}

/// Every RoomsSymbol name must be a symbol of this macOS (or one the Kit draws itself, "rooms.").
func checkSymbols() {
    let source = (try? String(contentsOfFile: "App/UI/Rooms/Kit/RoomsIcons.swift", encoding: .utf8)) ?? ""
    let block = source.components(separatedBy: "enum RoomsSymbol {").dropFirst().first?.components(separatedBy: "\n}").first ?? ""
    let names = block.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .flatMap { $0.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 }.map(\.element) }
    let missing = names.filter { !$0.hasPrefix("rooms.") && NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
    if names.isEmpty || !missing.isEmpty {
        FileHandle.standardError.write(Data("missing symbols: \(missing)\n".utf8))
        exit(1)
    }
}

MainActor.assumeIsolated {
    checkSymbols()
    _ = NSApplication.shared
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    for dark in [false, true] {
        let suffix = dark ? "-dark" : ""
        RoomsRender.write(AnyView(KitSheet()), size: RoomsLayout.window, dark: dark, to: out.appendingPathComponent("kit\(suffix).png"))
        RoomsRender.write(AnyView(PictureSheet()), size: RoomsLayout.window, dark: dark, to: out.appendingPathComponent("pictures\(suffix).png"))
    }
}
