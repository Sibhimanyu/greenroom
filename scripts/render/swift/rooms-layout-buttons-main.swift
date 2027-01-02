// Every place a layout is chosen, with nine layouts where there can be nine. Made-up names only. It uses only what
// was there before the small buttons too, so the same file draws "before".
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])

    final class Frames { var all: [String: CGRect] = [:] }
    /// Draws, and says how tall the choices with these ids stand together.
    @MainActor func draw(_ name: String, _ view: some View, size: CGSize, ids: [String] = []) {
        let frames = Frames()
        RoomsRender.write(AnyView(view.environment(\.roomsFrameProbe) { id, frame in frames.all[id] = frame }
            .roomsMenuHost()), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
        let found = ids.compactMap { frames.all[$0] }
        if let top = found.map(\.minY).min(), let bottom = found.map(\.maxY).max() {
            print("HEIGHT \(name): \(Int((bottom - top).rounded())) for \(found.count) choices")
        }
    }

    let store = SampleRoomStore(state: "room-recording")
    let names = ["Ravi Menon", "Anita Rao", "omar Haddad", "Élodie Petit", "Li Wei", "Maya Iyer", "Noor Khan", "Sam 10", "Sam 2"]
    let tints: [RoomTint] = [.honey, .terracotta, .oat, .wheat, .sage]
    let people = names.enumerated().map {
        RoomRecordingView.Person(id: UInt32($0.offset + 1), name: $0.element, tint: tints[$0.offset % 5], onScreen: true)
    }
    func own(_ name: String, _ roles: [RoomLayoutRole]) -> RoomOwnLayout {
        var layout = RoomOwnLayout(name: name, parts: [])
        for role in roles { _ = layout.add(role) }
        return layout
    }
    let mine = [own("Screen + chat", [.screen, .chat]), own("Our long Friday review layout", [.everyone, .question])]

    var model = store.current!
    var view = RoomRecordingView(sentence: "Anita Rao is talking over the screen", screen: true, people: people)
    view.mode = .screenAndSpeaker
    view.next.people = RoomRecordingNext.ordered(people.enumerated().map {
        RoomRecordingNextShown.Person(id: $0.element.id, name: $0.element.name, tint: $0.element.tint, talking: $0.offset == 4)
    })
    model.separate = view
    model.room.setup = model.room.setup ?? RoomSetup()
    model.room.setup?.ownLayouts = mine
    model.room.setup?.separateRecording = true
    model.room.setup?.recordingLayout = .screenAndSpeaker

    let recording = RoomRecordingViewRules.offer(chosen: .screenAndSpeaker,
                                                 own: mine, people: people.count)
    let ids = (recording.cards + recording.own).map(\.id) + ["One person", "Pick a person", RoomOwnRules.make]
    model.recordingReactions = true
    model.audienceReactions = true
    var next = model
    next.separate?.next.recording = true
    next.separate?.next.ready = .everyone
    next.separate?.next.readyTitle = "Gallery"

    let stage = { Brand.act }
    @MainActor func panel(_ model: RoomModel, floating: Bool = false, people: Bool = false) -> some View {
        RoomRecordingPanel(model: model, actions: store.actions, floating: floating, opensPeople: people) { stage() }
    }
    // Alone in the room, nothing shared, your own view recorded.
    var alone = store.current!
    alone.separate = nil
    alone.layoutPanel = RoomRecordingView()
    alone.iAmSharing = false
    alone.people = alone.people.filter(\.isYou)
    alone.recordingReactions = true
    draw("recording-alone", panel(alone).roomsPanel(), size: CGSize(width: RoomsLayout.panelMax, height: 900))
    var waiting = alone
    waiting.layoutPanel = nil
    waiting.separate = RoomRecordingView(mode: .screenAndMe, sentence: RoomAuto.waitsForScreen)
    draw("recording-alone-waiting", panel(waiting).roomsPanel(), size: CGSize(width: RoomsLayout.panelMax, height: 900))
    draw("recording-docked", panel(model).roomsPanel(), size: CGSize(width: RoomsLayout.panelMax, height: 900), ids: ids)
    draw("recording-next", panel(next).roomsPanel(), size: CGSize(width: RoomsLayout.panelMax, height: 900), ids: ids)
    draw("recording-window", panel(model, floating: true).background(Brand.quiet).environment(\.roomsOnCard, true),
         size: RoomRecordingViewRules.windowSize, ids: ids)
    draw("recording-window-small", panel(model, floating: true).background(Brand.quiet).environment(\.roomsOnCard, true),
         size: RoomRecordingViewRules.windowSmallest, ids: ids)
    draw("recording-wide", panel(next, floating: true).background(Brand.quiet), size: CGSize(width: 1200, height: 700), ids: ids)
    var person = next
    person.separate?.mode = .person(2)
    person.separate?.next.ready = .person(6)
    person.separate?.next.readyTitle = "Maya Iyer"
    draw("recording-person", panel(person).roomsPanel(), size: CGSize(width: RoomsLayout.panelMax, height: 900))
    draw("recording-people", panel(next, people: true).roomsPanel(), size: CGSize(width: RoomsLayout.panelMax, height: 900))

    var audienceModel = model
    var audience = RoomAudience()
    audience.isOn = true
    audience.isCardOpen = true
    audience.displays = [RoomAudienceDisplay(id: "1", name: "Hall screen")]
    audience.displayID = "1"
    audience.show.layout = .own(mine[0].id)
    var facts = RoomAudienceFacts()
    facts.chat = true
    facts.sharing = true
    audience.facts = facts
    audienceModel.audience = audience
    let cards = RoomAudienceLayouts.cards(chosen: audience.show.layout, own: mine)
    draw("audience", AudiencePanel(model: audienceModel, actions: store.actions),
         size: CGSize(width: RoomsLayout.panelMax, height: 900), ids: cards.map(\.id))
    draw("displays", DisplaysPanel(model: audienceModel, actions: store.actions, opened: .audience),
         size: CGSize(width: RoomsLayout.panelMax, height: 900), ids: cards.map(\.id))
    draw("displays-mine", DisplaysPanel(model: audienceModel, actions: store.actions, opened: .mine("mine")),
         size: CGSize(width: RoomsLayout.panelMax, height: 900))

    var page = model.settingsPage
    page.room.setup = model.room.setup
    page.room.setup?.onePicture = true
    page.room.setup?.uses = RoomScreenUses(audience: true)
    for (name, part) in [("settings-recording", RoomSetupPart.recording), ("settings-audience", .audience)] {
        draw(name, RoomSettingsView(page: page, actions: store.actions, part: part, onClose: {}),
             size: CGSize(width: RoomsLayout.panelMax, height: 900))
    }
    draw("settings-participants", RoomSettingsView(page: page, actions: store.actions, onClose: {}),
         size: CGSize(width: RoomsLayout.panelMax, height: 1300))
}
