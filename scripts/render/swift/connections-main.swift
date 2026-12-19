// Off-screen render of Settings -> Connections (every connector page, per state) and the setup guide's Sign in and Connect
// steps. Staged data only: made-up names and a made-up channel, no keys.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
typealias R = ConnectionsRules

@MainActor func shoot<V: View>(_ v: V, _ file: String, dark: Bool, width: CGFloat, height: CGFloat) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: width, height: height), styleMask: [.titled],
                       backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil); spin(1.0)
    host.layoutSubtreeIfNeeded()
    let b = host.bounds
    let rep = host.bitmapImageRepForCachingDisplay(in: b)!
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file)")
    win.orderOut(nil)
}

func sampleAvatar() -> String {
    let image = NSImage(size: NSSize(width: 88, height: 88), flipped: false) { rect in
        NSColor(srgbRed: 0.18, green: 0.38, blue: 0.09, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect).fill()
        let text = NSAttributedString(string: "SC", attributes: [
            .font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor.white])
        let t = text.size()
        text.draw(at: NSPoint(x: (rect.width - t.width) / 2, y: (rect.height - t.height) / 2))
        return true
    }
    let path = "\(outDir)/sample-avatar.png"
    try! NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    return URL(fileURLWithPath: path).absoluteString
}

// MARK: The shell around a page

/// What the real tab computes: the three states, and the quiet line while signed out.
struct World {
    var signedIn = true
    var accountAvailable = true
    var zoomReady = false
    var youtubeChannels = 0
    var workDriveReady = false
    func state(_ s: R.Service) -> R.ConnectorState {
        let ready: Bool
        switch s { case .zoom: ready = zoomReady; case .youtube: ready = youtubeChannels > 0; case .workdrive: ready = workDriveReady }
        if s == .workdrive && !signedIn { return .setUpNeeded }
        return R.connectorState(ready: ready, signedIn: signedIn, accountAvailable: accountAvailable)
    }
    var items: [ConnectorRowItem] { R.listed(accountAvailable: accountAvailable).map { ConnectorRowItem(service: $0, state: state($0)) } }
}

struct Shell<Detail: View>: View {
    let world: World
    @State var selected: R.Service
    var conflict: R.Service? = nil
    @ViewBuilder let detail: () -> Detail
    var body: some View {
        ConnectionsShell(items: world.items, selected: $selected,
                         showsSignedOutLine: world.accountAvailable && !world.signedIn, onSignIn: {}) {
            VStack(spacing: 0) {
                if let conflict {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(R.conflictText(conflict), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                        HStack { Button(R.useAccountButton) {}; Button(R.keepThisMacButton) {} }.controlSize(.small)
                    }
                    .padding(.horizontal, 20).padding(.top, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                detail()
            }
        }
    }
}

// MARK: Zoom

struct ZoomSample: View {
    let world: World
    let choice: ZoomRouteChoice
    let entry: ZoomSetupEntry
    let signedInZoom: Bool
    @State var prefersSignIn = false
    @State var name = "Sample Host"
    @State var hide = false

    init(world: World, sdk: Bool, s2s: Bool, sdkHalf: Bool = false, comingSoon: Bool = true) {
        self.world = world
        signedInZoom = false
        choice = ZoomRouteChoiceRules.choice(ZoomRouteChoiceFacts(
            route: ZoomRouteFacts(signedIn: false, accountName: "Sample Host", accountEmail: "host@example.com",
                                  endpointSet: true, ownSDKComplete: sdk, ownS2SComplete: s2s,
                                  sdkClientID: "SampleClientID9z7Q", prefersSignIn: false, signInComingSoon: comingSoon),
            ownSDKStarted: sdk || sdkHalf, ownS2SStarted: s2s, signingIn: false))
        entry = ZoomGuideFlowRules.setupEntry(ZoomGuideFlowFacts(sdkFilled: sdk ? 2 : (sdkHalf ? 1 : 0), s2sFilled: s2s ? 3 : 0,
                                                                 check: sdk && s2s ? .passed : .notRun))
    }

    var header: AnyView {
        AnyView(ConnectorHeader(service: .zoom, state: world.state(.zoom), line: "\(choice.selected.title) \u{00B7} \(choice.status)",
                                note: choice.signInComingSoon ? R.zoomSignInSoon : nil) {
            Button(entry.title) {}.buttonStyle(.borderedProminent).tint(Brand.buttonFill)
        })
    }

    var body: some View {
        ZoomPageContent(
            header: header, displayName: $name, hideSelfView: $hide, prefersSignIn: $prefersSignIn, choice: choice,
            signIn: ZoomSignInSection(signedIn: nil, signingIn: false, error: nil, setupNote: nil, check: nil,
                                      onSignIn: {}, onCancel: {}, onSignOut: { true }, compact: true),
            setupCheck: ZoomSetupCheckRow(lines: []),
            setupEntry: entry,
            onStartOver: entry.title != "Set up Zoom\u{2026}" ? {} : nil)
    }
}

// MARK: YouTube

struct YouTubePage: View {
    let world: World
    let channels: [YouTubeConnectedChannel]
    var ownApp = false
    var ownSet = false
    @State var mode: YouTubeUploadMode = .ask
    @State var privacy = "unlisted"
    @State var kids: Bool? = false
    @State var usesOwn = false

    init(world: World, channels: [YouTubeConnectedChannel], ownApp: Bool = false, ownSet: Bool = false) {
        self.world = world; self.channels = channels; self.ownApp = ownApp; self.ownSet = ownSet
        _usesOwn = State(initialValue: ownApp)
    }

    var body: some View {
        let facts = YouTubeAccountFacts(
            route: YouTubeRouteFacts(prefersOwnApp: ownApp, sharedClientID: "123-sample.apps.googleusercontent.com",
                                     ownClientID: ownSet ? "1234-sample.apps.googleusercontent.com" : "", ownClientSecret: ownSet ? "secret" : ""),
            signedIn: !channels.isEmpty, tokenApp: ownApp ? .own : .shared, channelName: channels.first?.name, signingIn: false)
        let header = AnyView(ConnectorHeader(service: .youtube, state: world.state(.youtube),
                                             line: R.channelsLine(count: channels.count, firstName: channels.first?.name)) { EmptyView() })
        YouTubePageContent(
            header: header, uploadMode: $mode, privacy: $privacy, madeForKids: $kids, usesOwnApp: $usesOwn,
            account: facts, channel: channels.first?.channel,
            channelRows: YouTubeChannelRules.rows(channels, defaultID: channels.first?.id ?? ""),
            uploading: false, status: "", signIn: {}, signOut: {})
    }
}

// MARK: WorkDrive

func workDrivePage(_ world: World, connecting: Bool = false) -> some View {
    let connected = world.workDriveReady && world.signedIn
    let line: String = !world.signedIn ? "Sign in to Greenroom first: WorkDrive is kept in your account."
        : connected ? "Zoho WorkDrive \u{00B7} United States" : (connecting ? "Finish in your browser\u{2026}" : "Not connected")
    let header = AnyView(ConnectorHeader(service: .workdrive, state: world.state(.workdrive), line: line) {
        if world.signedIn {
            if connected { Button("Disconnect") {} }
            else if connecting { HStack { ProgressView().controlSize(.small); Button("Cancel") {} } }
            else { Button("Connect WorkDrive") {}.buttonStyle(.borderedProminent).tint(Brand.buttonFill) }
        }
    })
    return WorkDriveContent(header: header)
}

// MARK: The guide

/// The guide's frame around one step: the title bar, the step, and the footer with its dots.
struct GuideFrame<Step: View>: View {
    let current: String
    let nextTitle: String
    let section: String
    let pages: [String]
    @ViewBuilder let step: () -> Step
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8).fill(Brand.green).frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Set up Greenroom").font(.headline)
                    Text("\(section) \u{00B7} \((pages.firstIndex(of: current) ?? 0) + 1) of \(pages.count)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "xmark")
            }
            .padding(20)
            Divider()
            step().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(24)
            Divider()
            VStack(spacing: 16) {
                HStack(spacing: 4) {
                    ForEach(pages, id: \.self) { p in
                        VStack(spacing: 8) {
                            Circle().fill(p == current ? Brand.green : Color.secondary.opacity(0.3)).frame(width: p == current ? 12 : 8, height: 12)
                            Text(p).font(.caption).fontWeight(p == current ? .semibold : .regular)
                                .foregroundStyle(p == current ? Color.primary : Color.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                HStack(spacing: 12) {
                    Button("Back") {}
                    Text("Changes save automatically").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(nextTitle) {}.buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
        }
    }
}
let guidePages = ["Welcome", "Sign in", "Connect", "Zoom", "Workspace", "Permissions", "YouTube", "Cues", "Finish"]

/// The Settings window's toolbar: the tabs, in order, Connections chosen.
struct TabStrip: View {
    var body: some View {
        HStack(spacing: 6) {
            ForEach(MorePanelRules.tabs(includingAccount: true), id: \.id) { tab in
                let on = tab.id == "connections"
                VStack(spacing: 3) {
                    Image(systemName: tab.symbol).font(.system(size: 18))
                    Text(tab.title).font(.caption)
                }
                .foregroundStyle(on ? Brand.text : Color.secondary)
                .frame(width: 76, height: 48)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.secondary.opacity(0.16) : Color.clear))
            }
        }
        .padding(8)
    }
}

MainActor.assumeIsolated {
    let avatar = sampleAvatar()
    func ch(_ id: String, _ name: String, app: YouTubeGoogleApp = .shared) -> YouTubeConnectedChannel {
        YouTubeConnectedChannel(id: id, name: name, avatarURL: avatar, app: app)
    }
    let one = [ch("c1", "Sample Classroom")]
    let three = [ch("c1", "Sample Classroom"), ch("c2", "Sample Lab Notes"), ch("c3", "Sample Talks")]
    let W: CGFloat = 760, H: CGFloat = 700
    for dark in [false, true] {
        let t = dark ? "dark" : "light"
        shoot(VStack(spacing: 0) { TabStrip(); Divider() }, "00-settings-tabs-\(t)", dark: dark, width: W, height: 74)

        // Zoom
        let w0 = World()
        shoot(Shell(world: w0, selected: .zoom) { ZoomSample(world: w0, sdk: false, s2s: false) }, "01-zoom-own-app-not-set-up-\(t)", dark: dark, width: W, height: H)
        var w1 = World(); w1.zoomReady = true; w1.youtubeChannels = 1; w1.workDriveReady = true
        shoot(Shell(world: w1, selected: .zoom) { ZoomSample(world: w1, sdk: true, s2s: true) }, "02-zoom-connected-own-app-set-\(t)", dark: dark, width: W, height: H)
        var w2 = w1; w2.signedIn = false
        shoot(Shell(world: w2, selected: .zoom) { ZoomSample(world: w2, sdk: true, s2s: true) }, "03-zoom-signed-out-on-this-mac-only-\(t)", dark: dark, width: W, height: H)
        var w3 = w1; w3.zoomReady = false
        shoot(Shell(world: w3, selected: .zoom) { ZoomSample(world: w3, sdk: false, s2s: false, sdkHalf: true) }, "04-zoom-half-set-up-\(t)", dark: dark, width: W, height: H)
        shoot(Shell(world: w1, selected: .zoom, conflict: .zoom) { ZoomSample(world: w1, sdk: true, s2s: true) }, "05-zoom-account-differs-question-\(t)", dark: dark, width: W, height: H)

        // YouTube
        var y0 = World(); y0.zoomReady = true
        shoot(Shell(world: y0, selected: .youtube) { YouTubePage(world: y0, channels: []) }, "10-youtube-no-channels-\(t)", dark: dark, width: W, height: 800)
        var y1 = y0; y1.youtubeChannels = 1
        shoot(Shell(world: y1, selected: .youtube) { YouTubePage(world: y1, channels: one) }, "11-youtube-one-channel-\(t)", dark: dark, width: W, height: 800)
        var y3 = y0; y3.youtubeChannels = 3; y3.workDriveReady = true
        shoot(Shell(world: y3, selected: .youtube) { YouTubePage(world: y3, channels: three) }, "12-youtube-three-channels-\(t)", dark: dark, width: W, height: 860)
        shoot(Shell(world: y0, selected: .youtube) { YouTubePage(world: y0, channels: [], ownApp: true) }, "13-youtube-own-app-not-set-up-\(t)", dark: dark, width: W, height: 800)
        var y4 = y1; y4.signedIn = false
        shoot(Shell(world: y4, selected: .youtube) { YouTubePage(world: y4, channels: one) }, "14-youtube-signed-out-on-this-mac-only-\(t)", dark: dark, width: W, height: 800)

        // WorkDrive
        var d0 = World(); d0.zoomReady = true
        shoot(Shell(world: d0, selected: .workdrive) { workDrivePage(d0) }, "20-workdrive-not-connected-\(t)", dark: dark, width: W, height: 520)
        var d1 = d0; d1.workDriveReady = true
        shoot(Shell(world: d1, selected: .workdrive) { workDrivePage(d1) }, "21-workdrive-connected-\(t)", dark: dark, width: W, height: 520)
        var d2 = d0; d2.signedIn = false
        shoot(Shell(world: d2, selected: .workdrive) { workDrivePage(d2) }, "22-workdrive-signed-out-\(t)", dark: dark, width: W, height: 520)
        // A build without the Account tab: two connectors, no signed-out line, no "On this Mac only".
        var n0 = w1; n0.accountAvailable = false; n0.signedIn = false
        shoot(Shell(world: n0, selected: .zoom) { ZoomSample(world: n0, sdk: true, s2s: true) }, "23-no-account-build-\(t)", dark: dark, width: W, height: H)

        // The guide
        let gw: CGFloat = 680, gh: CGFloat = 700
        shoot(GuideFrame(current: "Sign in", nextTitle: R.guideNextTitle(onAccountPage: false), section: "Your accounts", pages: guidePages) {
            AccountGuideStep()
        }, "30-guide-sign-in-signed-out-\(t)", dark: dark, width: gw, height: gh)
        shoot(GuideFrame(current: "Sign in", nextTitle: R.guideNextTitle(onAccountPage: true), section: "Your accounts", pages: guidePages) {
            AccountGuideStep(profileName: "Sample Host", profileEmail: "host@example.com")
        }, "31-guide-sign-in-signed-in-\(t)", dark: dark, width: gw, height: gh)
        shoot(GuideFrame(current: "Sign in", nextTitle: R.guideNextTitle(onAccountPage: false), section: "Your accounts", pages: guidePages) {
            AccountGuideStep(signingIn: true, code: "K7Q-2MX")
        }, "32-guide-sign-in-waiting-\(t)", dark: dark, width: gw, height: gh)

        let fresh = R.guideCards(R.GuideFacts(signedIn: false))
        shoot(GuideFrame(current: "Connect", nextTitle: "Set up Zoom", section: "Your accounts", pages: guidePages) {
            ConnectGuideStep(cards: fresh)
        }, "33-guide-connect-fresh-signed-out-\(t)", dark: dark, width: gw, height: gh)
        let some = R.guideCards(R.GuideFacts(signedIn: true, zoomReady: true, zoomLine: "Your own Zoom apps are ready",
                                             youtubeChannels: 0, workDriveReady: false, skipped: [.youtube]))
        shoot(GuideFrame(current: "Connect", nextTitle: "Set up Zoom", section: "Your accounts", pages: guidePages) {
            ConnectGuideStep(cards: some)
        }, "34-guide-connect-zoom-done-youtube-skipped-\(t)", dark: dark, width: gw, height: gh)
        let all = R.guideCards(R.GuideFacts(signedIn: true, zoomReady: true, zoomLine: "Your own Zoom apps are ready",
                                            youtubeChannels: 3, youtubeFirstName: "Sample Classroom", workDriveReady: true))
        shoot(GuideFrame(current: "Connect", nextTitle: "Set up Zoom", section: "Your accounts", pages: guidePages) {
            ConnectGuideStep(cards: all)
        }, "35-guide-connect-all-connected-\(t)", dark: dark, width: gw, height: gh)
    }
}
