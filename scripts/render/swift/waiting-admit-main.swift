// Off-screen render of the waiting room section inside the People panel (fake names):
// ready (Admit all (3)), one row Admitting, Admit all Admitting, and the failure line.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func save(_ view: some View, _ size: NSSize, _ name: String, appearance: NSAppearance.Name) {
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
        .background(MeetingTheme.window).environment(\.colorScheme, .dark))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: appearance)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

let people = [WaitingPerson(id: 11, name: "Priya Nair"), WaitingPerson(id: 12, name: "Sam Weller"), WaitingPerson(id: 13, name: "Ana Ruiz")]
let rows = people.map { MeetingWaitingRow(id: $0.id, name: $0.name) }
let me = MeetingParticipantRow(id: 1, name: "Sibhimanyu V", tags: ["Host", "me"])
let content = MeetingParticipantsContent(waiting: rows, canDeny: true, isHost: true, hands: [], everyone: [me], total: 1)

@MainActor func shot(_ name: String, _ prepare: (WaitingAdmitModel) -> Void) {
    let model = WaitingAdmitModel.shared
    model.reset()
    model.backend = .init(admitOne: { _ in true }, admitAll: { true }, waiting: { people }, record: { _, _, _ in })
    prepare(model)
    for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        save(MeetingParticipantsPanel(content: content, actions: MeetingParticipantsActions()),
             NSSize(width: 340, height: 300), "\(name)-\(suffix)", appearance: appearance)
    }
}

MainActor.assumeIsolated {
    shot("waiting-1-ready") { _ in }
    shot("waiting-2-one-admitting") { $0.admit(people[0]) }
    shot("waiting-3-admit-all-admitting") { $0.admitAll(people) }
    shot("waiting-4-failed") {
        $0.backend.admitOne = { _ in false }
        $0.admit(people[0])
    }
    WaitingAdmitModel.shared.reset()
}
