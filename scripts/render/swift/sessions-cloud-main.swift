// Off-screen render of the Sessions library with the cloud (docs/specs/workdrive-sharing.md W100 to W119). Sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let now = Date()
func ago(_ h: Double) -> Date { now.addingTimeInterval(-h * 3600) }

func card(_ id: String, _ title: String, _ kind: SessionKind, hours: Double, minutes: Double, _ tweak: (inout SessionCardModel) -> Void = { _ in }) -> SessionCardModel {
    var c = SessionCardModel(id: id, title: title, kind: kind, date: ago(hours), duration: minutes * 60, isUploaded: false, isAnalysed: false)
    tweak(&c)
    return c
}
let cards: [SessionCardModel] = [
    card("1", "Intro to cells, week 3", .classSession, hours: 2, minutes: 48) { $0.cloud.uploading = 0.42 },
    card("2", "Product demo for Meera", .recording, hours: 5, minutes: 12) { $0.cloud.inCloud = true; $0.cloud.versions = 3; $0.cloud.sharedWith = 2 },
    card("3", "Quarterly review talk", .presentation, hours: 27, minutes: 31) { $0.cloud.inCloud = true; $0.cloud.versions = 1 },
    card("4", "Lab safety walkthrough", .recording, hours: 30, minutes: 9),
    card("5", "Ravi: poetry reading", .recording, hours: 52, minutes: 22) { c in
        c.isRemote = true; c.remoteOwner = "Ravi Menon"
        c.cloud = { var s = CloudStatus(); s.onThisMac = false; s.inCloud = true; s.isOwner = false; s.sharedWithMe = true; s.versions = 2; return s }() },
    card("6", "Studio tour, saved from my other Mac", .recording, hours: 74, minutes: 17) { c in
        c.isRemote = true
        c.cloud = { var s = CloudStatus(); s.onThisMac = false; s.inCloud = true; s.versions = 4; return s }() },
    card("7", "Workshop (upload stopped)", .classSession, hours: 96, minutes: 64) { $0.cloud.problem = "Your WorkDrive is full." },
]

struct Sidebar: View {
    var place: CloudPlace = .all
    var body: some View {
        let q = SessionsQuery(cards: cards)
        List {
            Section("Library") {
                ForEach(CloudPlace.allCases) { p in Label(p.rawValue, systemImage: p.symbol).badge(q.count(for: p)).tag(p) }
            }
            Section("Kind") {
                ForEach(SessionsShow.allCases.filter { $0 != .everything }) { s in Label(s.rawValue, systemImage: s.symbol).badge(q.count(for: s)) }
            }
            Section("Needs you") {
                ForEach(SessionsNeed.allCases) { n in Label(n.rawValue, systemImage: n.symbol).badge(q.count(for: n)) }
            }
        }
        .listStyle(.sidebar)
        .frame(width: 220)
    }
}

struct Library: View {
    var place: CloudPlace = .all
    var body: some View {
        let q = SessionsQuery(cards: cards, place: place, now: now)
        HStack(spacing: 0) {
            Sidebar(place: place)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Sessions").font(.title2.weight(.bold))
                    Text(q.subtitle).font(.callout).foregroundStyle(.secondary)
                }.padding([.horizontal, .top], 24).padding(.bottom, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(q.visible) { c in
                            SessionRow(card: c, image: nil, now: now, selected: c.id == "2", menu: { EmptyView() })
                        }
                    }.padding(.horizontal, 24)
                }
            }.frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

struct Empty: View {
    let place: CloudPlace
    let signedIn: Bool
    let connected: Bool
    var body: some View {
        VStack(spacing: 12) {
            ContentUnavailableView(place.emptyTitle, systemImage: place.symbol, description: Text(place.emptyHint(signedIn: signedIn, connected: connected)))
            if place.needsAccount, !signedIn { Button("Sign in to Greenroom") {}.buttonStyle(.borderedProminent) }
            else if place == .inTheCloud, !connected { Button("Connect WorkDrive") {}.buttonStyle(.borderedProminent) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

let ctx = CloudContext(signedIn: true, connected: true)
func at(_ h: Double) -> Date { ago(h) }
let versions = VersionRows.merge(
    local: [LocalVersionInfo(id: "20261218T101500Z-a1b2c3d4", author: "Sibhi", created: at(5), name: "First cut"),
            LocalVersionInfo(id: "20261218T131500Z-0000beef", author: "Sibhi", created: at(2), name: "Final for YouTube")],
    cloud: [CloudVersionInfo(id: "7", name: "20261218T101530Z-Sibhi-20261218T101500Z-a1b2c3d4.version.json", by: "Sibhi", at: at(5)),
            CloudVersionInfo(id: "9", name: "20261218T150000Z-Meera-20261218T145900Z-ffffffff.version.json", by: "Meera Iyer", at: at(0.5))],
    openID: "20261218T101500Z-a1b2c3d4")

struct Side<V: View>: View {
    let content: V
    var body: some View { VStack(alignment: .leading, spacing: 8) { content }.padding(16).frame(width: 300, alignment: .topLeading) }
}
func cardState(_ s: CloudStatus, _ c: CloudContext, v: [VersionRow] = []) -> some View {
    Side(content: VStack(alignment: .leading, spacing: 8) {
        CloudCardView(status: s, actions: CloudRules.actions(for: s, context: c).filter { $0.action != .share }, needsSignIn: !c.signedIn,
                      needsConnect: c.signedIn && !c.connected)
        VersionsListView(rows: v, you: "Sibhi", now: now)
    })
}
struct Cards: View {
    var body: some View {
        var local = CloudStatus()
        var up = CloudStatus(); up.uploading = 0.42
        var both = CloudStatus(); both.inCloud = true; both.sharedWith = 2; both.versions = 4
        var changed = both; changed.changedSinceUpload = true
        return HStack(alignment: .top, spacing: 0) {
            cardState(local, CloudContext(signedIn: true, connected: false))
            Divider()
            cardState(up, ctx)
            Divider()
            cardState(both, ctx, v: versions)
            Divider()
            cardState(changed, ctx)
        }
    }
}

func save<V: View>(_ view: V, _ size: NSSize, _ dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

for dark in [false, true] {
    let s = dark ? "dark" : "light"
    save(Library(place: .all), NSSize(width: 1000, height: 700), dark, "library-all-\(s)")
    save(Library(place: .inTheCloud), NSSize(width: 1000, height: 700), dark, "library-cloud-\(s)")
    save(Library(place: .sharedWithMe), NSSize(width: 1000, height: 420), dark, "library-shared-\(s)")
    save(Empty(place: .inTheCloud, signedIn: false, connected: false), NSSize(width: 640, height: 360), dark, "empty-signed-out-\(s)")
    save(Empty(place: .inTheCloud, signedIn: true, connected: false), NSSize(width: 640, height: 360), dark, "empty-connect-\(s)")
    save(Empty(place: .inTheCloud, signedIn: true, connected: true), NSSize(width: 640, height: 360), dark, "empty-cloud-\(s)")
    save(Cards(), NSSize(width: 1220, height: 520), dark, "cloud-card-states-\(s)")
}
