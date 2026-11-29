// Off-screen render of the two edit sheets (MeetingEditContent: Personal room, scheduled
// Edit, New), light and dark, in their states. Sample data only; nothing calls Zoom.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let withCode = MeetingInvite(joinURL: "https://us05web.zoom.us/j/3542471135?pwd=Xk3mQpL9aT2vN8sRyZ1bC4dE6fG7hJ.1",
                             passcode: "Room_42", hasPasscode: true, authenticatedOnly: false)
let noCode = MeetingInvite(joinURL: withCode.joinURL, passcode: "", hasPasscode: false, authenticatedOnly: false)

func loadedOptions(waiting: Bool) -> MeetingOptions {
    MeetingOptions(studentsJoinDirectly: !waiting, joinBeforeHost: false, muteUponEntry: true,
                   hostVideo: true, participantVideo: false)
}

struct Case: View {
    var title = "Personal room"
    var number: String? = "354 247 1135"
    var schedule = false
    @State var request: NewMeetingRequest
    var invite: MeetingInvite? = withCode
    var loading = false
    var loaded = true
    var changed = true
    var message: String?
    var primary = "Save"
    @State var revealed = false
    var copied = false
    var deletable = false
    var cap: CGFloat = 3000
    var body: some View {
        MeetingEditContent(title: title, numberText: number, showsSchedule: schedule, request: $request,
                           invite: invite, loading: loading, loaded: loaded, saving: false, changed: changed,
                           message: message, primaryTitle: primary, revealed: $revealed, showCopied: copied, scrollCap: cap,
                           onDelete: deletable ? {} : nil, onCancel: {}, onSave: {})
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

func room(waiting: Bool, passcode: String = "") -> NewMeetingRequest {
    var r = NewMeetingRequest(name: "")
    r.options = loadedOptions(waiting: waiting)
    r.options.passcode = passcode
    return r
}

func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func shoot<V: View>(_ v: V, _ file: String, dark: Bool) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 560, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v)
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil)
    spin(0.8)
    win.setContentSize(host.fittingSize); spin(0.6); host.layoutSubtreeIfNeeded()
    win.setContentSize(host.fittingSize); spin(0.3)
    let b = host.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = b.size
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file) \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
}

func weekly() -> NewMeetingRequest {
    var r = NewMeetingRequest(name: "Weekly team sync")
    r.kind = .weekly; r.days = [2, 4]; r.hour = 10; r.minute = 30; r.durationMinutes = 45
    r.options = loadedOptions(waiting: true)
    return r
}
func once() -> NewMeetingRequest {
    var r = NewMeetingRequest(name: "Planning session")
    r.kind = .once
    r.onceStart = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14, minute: 30))!
    r.options = loadedOptions(waiting: false)
    return r
}

for dark in [false, true] {
    let t = dark ? "dark" : "light"
    // Personal room
    shoot(Case(request: room(waiting: false), invite: nil, loading: true, loaded: false, changed: false), "room-loading-\(t)", dark: dark)
    shoot(Case(request: room(waiting: true), changed: false), "room-loaded-waiting-on-\(t)", dark: dark)
    shoot(Case(request: room(waiting: false)), "room-waiting-off-with-passcode-\(t)", dark: dark)
    shoot(Case(request: room(waiting: false), invite: noCode), "room-waiting-off-no-passcode-rule-\(t)", dark: dark)
    shoot(Case(request: room(waiting: false, passcode: "Ab1@-_*xyz1"), invite: noCode), "room-passcode-invalid-\(t)", dark: dark)
    shoot(Case(request: room(waiting: false), changed: false, revealed: true), "room-passcode-revealed-\(t)", dark: dark)
    shoot(Case(request: room(waiting: false), changed: false, copied: true), "room-copied-\(t)", dark: dark)
    shoot(Case(request: room(waiting: true),
               message: MeetingEditRules.keptSentence([.muteUponEntry, .hostVideo], waitingRoom: nil)), "room-kept-\(t)", dark: dark)
    shoot(Case(request: room(waiting: true), invite: noCode,
               message: PersonalRoomSettingsRules.sentence(.keptOnNeedsPasscode)), "room-refused-\(t)", dark: dark)
    shoot(Case(request: room(waiting: false), invite: nil, loaded: false, changed: false,
               message: "Zoom couldn\u{2019}t do that: Invalid access token, does not contain scopes."), "room-load-failed-\(t)", dark: dark)
    // The real cap: the sheet scrolls past 520pt of sections.
    shoot(Case(title: "Edit meeting", number: "812 3456 7890", schedule: true, request: weekly(), deletable: true, cap: 520),
          "edit-weekly-scrolling-\(t)", dark: dark)
    // Scheduled meeting, Edit
    shoot(Case(title: "Edit meeting", number: "812 3456 7890", schedule: true, request: weekly(), changed: false, deletable: true),
          "edit-weekly-\(t)", dark: dark)
    shoot(Case(title: "Edit meeting", number: "812 3456 7890", schedule: true, request: once(), invite: noCode, deletable: true),
          "edit-once-\(t)", dark: dark)
    // New, each Repeats choice
    var n = NewMeetingRequest(name: "")
    shoot(Case(title: "New scheduled meeting", number: nil, schedule: true, request: n, invite: nil, changed: true, primary: "Create"),
          "new-no-fixed-time-\(t)", dark: dark)
    n.kind = .once
    n.name = "Planning session"
    n.onceStart = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14, minute: 30))!
    shoot(Case(title: "New scheduled meeting", number: nil, schedule: true, request: n, invite: nil, primary: "Create"),
          "new-once-\(t)", dark: dark)
    n.kind = .weekly; n.days = [2, 4]; n.name = "Weekly team sync"
    shoot(Case(title: "New scheduled meeting", number: nil, schedule: true, request: n, invite: nil, primary: "Create"),
          "new-weekly-\(t)", dark: dark)
}
