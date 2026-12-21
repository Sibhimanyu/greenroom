//
//  GreenroomApp.swift
//  Greenroom
//
//  One coordinator instance, shared between the main window and the
//  Settings scene (SwiftUI scenes don't otherwise share view state) - so
//  editing a setting there is instantly reflected in the main window's
//  behavior, not a separate copy.
//
import AppKit
import SwiftUI
import Sparkle
import Heresay

/// App-wide external links, defined once so the in-app entry points and
/// the site can't drift.
enum AppLinks {
    /// The public "how it works & why it's safe" transparency page.
    static let safety = URL(string: "https://sibhimanyu.github.io/greenroom/how-it-works.html")!
    /// The product site - also the DEFAULT page the main-pane browser
    /// opens on a fresh install, until the user sets their own URL.
    static let site = "https://sibhimanyu.github.io/greenroom/index.html"
}

/// Brand tokens applied EXPLICITLY at every scene root. The asset-catalog
/// AccentColor + NSAccentColorName cover most controls, but AppKit lets a
/// user-chosen System Settings accent override the app's - which left
/// borderedProminent buttons blue while everything else went green
/// (reported live, twice). An explicit .tint outranks that negotiation.
enum Brand {
    static let green = Color("AccentColor")

    /// The accent darkened to #4E8C30 for fills that carry a WHITE label
    /// (Start button, segmented selection): white on `green` measures about
    /// 2.9, on this about 4.1. Tint and rings keep `green`.
    static let buttonFill = Color(nsColor: NSColor(srgbRed: 0x4E / 255, green: 0x8C / 255,
                                                   blue: 0x30 / 255, alpha: 1))

    /// The deep green `--brand-green` #2F6118 as a fixed FILL for a surface that carries a WHITE label
    /// (the panel's "is sharing" button): white on it measures 7.38. `green` fails there (about 2.9) and
    /// `buttonFill` is only about 4.1; `text` turns lime in dark mode, which white cannot sit on.
    static let labelFill = Color(nsColor: NSColor(srgbRed: 0x2F / 255, green: 0x61 / 255, blue: 0x18 / 255, alpha: 1))

    /// Green that is allowed to be TEXT.
    ///
    /// `Brand.green` is the asset-catalog accent, which controls tint and is a
    /// FILL. DESIGN.md's hard rule is that the logo's lime fails AA at every
    /// text size on white (2.25), so anything green with words in it uses this
    /// instead: `--brand-green` #2F6118, which measures 7.38.
    ///
    /// Dynamic, because the rule is about the background and not about the
    /// colour. #2F6118 on a dark window is as unreadable as lime on a white
    /// one, so dark mode gets the lime - where it passes comfortably. Written
    /// as an NSColor because SwiftUI has no appearance-aware Color literal.
    static let text = Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return dark
            ? NSColor(srgbRed: 0x78 / 255, green: 0xC0 / 255, blue: 0x00 / 255, alpha: 1)
            : NSColor(srgbRed: 0x2F / 255, green: 0x61 / 255, blue: 0x18 / 255, alpha: 1)
    })

    /// Green for LINKS and small green words on a window or pop-out (owner, 2026-12-13): `--brand-green` #2F6118 on
    /// light (7.38), the app accent #5FA83C on dark, never the logo's lime, which `text` turns into on dark and which
    /// read as the lime-as-text DESIGN.md forbids. #5FA83C measures about 6.4 on a dark window. Over a black
    /// picture or scrim (a preview capsule) use `text`, whose lime is for that.
    static let link = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x5F / 255, green: 0xA8 / 255, blue: 0x3C / 255, alpha: 1)
            : NSColor(srgbRed: 0x2F / 255, green: 0x61 / 255, blue: 0x18 / 255, alpha: 1)
    })

    /// The name "Greenroom" wherever it's set as a wordmark: one colour, as in
    /// the lockup (Branding/greenroom-mark). `--brand-deep` #00401C on light,
    /// white on dark. Never lime and never two-tone - DESIGN.md, Logo.
    static let name = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .white
            : NSColor(srgbRed: 0x00 / 255, green: 0x40 / 255, blue: 0x1C / 255, alpha: 1)
    })

    /// The logo's lime, `--accent-lime` #78C000. Fills, tints, shapes. Never
    /// text - see `Brand.text`.
    static let fill = Color(nsColor: NSColor(srgbRed: 0x78 / 255,
                                             green: 0xC0 / 255,
                                             blue: 0x00 / 255, alpha: 1))

    /// The de-emphasis grey charts draw context in, so the one series that
    /// matters is the only thing carrying colour.
    static let recessive = Color(nsColor: .tertiaryLabelColor)

    /// DESIGN.md's `--net` #B9770E: amber, for warnings and network or connection trouble (no longer "leaves your
    /// Mac": owner decision 2026-12-18). Not for small text - see `netText`.
    static let net = Color(nsColor: NSColor(srgbRed: 0xB9 / 255, green: 0x77 / 255,
                                            blue: 0x0E / 255, alpha: 1))

    /// The same meaning as words. `--net-text` #96600A on light, where `--net`
    /// fails as small text; `--net` itself on dark, where the darker step
    /// would sink into the window.
    static let netText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0xB9 / 255, green: 0x77 / 255, blue: 0x0E / 255, alpha: 1)
            : NSColor(srgbRed: 0x96 / 255, green: 0x60 / 255, blue: 0x0A / 255, alpha: 1)
    })
}

@main
struct GreenroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = CoordinatorController()
    /// One editor document for the life of the app, shown as a page of the main
    /// window (MainPage.editor), opened by the session page's Edit button.
    @StateObject private var editor = EditorViewModel()

    /// Sparkle auto-updater: checks the appcast (SUFeedURL in Info.plist)
    /// every SUScheduledCheckInterval and offers "Install and Relaunch" -
    /// installed copies stop needing hand-delivered zips. Updates are
    /// EdDSA-verified against SUPublicEDKey, so only zips signed with our key
    /// install. Nothing installs unattended: SUAutomaticallyUpdate is
    /// deliberately unset, so an update is always an offer.
    /// UpdateGate refuses a scheduled check while a class is running - the
    /// interval in Info.plist says how often, the gate says when not.
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: UpdateGate.shared, userDriverDelegate: nil)

    init() {
        let updater = updaterController
        MandatoryUpdateScreen.shared.start { updater.checkForUpdates(nil) }
        Heresay.configure(
            key: "pk_Bt1i6kv0DKI4Wcm-AzYdlYu2",
            url: URL(string: "https://heresay-sibhi.web.app")!,
            // Steps: "What's going on?" rows, then the text (owner's pick, 2026-11-24).
            style: HeresayStyle(label: "App feedback", layout: .steps),
            // .crash included: after a crash Heresay's own prompt offers the report, and
            // Greenroom's redacted log errors reach it through AppLog (docs/specs/crash-reports.md).
            nudge: .all
        )
    }

    var body: some Scene {
        // Window (single, id-addressable), not WindowGroup: closing the
        // WindowGroup window destroyed it with NO recreation path - dock
        // reopen, the reopen Apple event, and "Show Greenroom" (which can
        // only order front an EXISTING window) all failed, leaving the
        // app running windowless (reproduced live). A Window scene
        // recreates via openWindow(id:) and dock reopen reliably.
        Window("Greenroom", id: "main") {
            ContentView()
                .environmentObject(coordinator)
                .environmentObject(editor)
                .tint(Brand.green)
                .heresay()
                // The launch: the mark plays over a frosted window, once.
                .background(LaunchSplashCover())
                // Only you see this window: a frosted background, opaque content.
                .background(FrostedWindow())
                #if DEBUG
                .background(DebugTourBridge(editor: editor))
                #endif
                // Once per install, and never over onboarding: on a first
                // run it waits for the setup guide's window to close.
                .onAppear { if !coordinator.showOnboarding { Heresay.introduce() } }
                .onChange(of: coordinator.showOnboarding) { _, showing in
                    if !showing { Heresay.introduce() }
                }
        }
        // Derived from Home's two columns, not chosen - see
        // ContentView.minimumWindowWidth.
        .defaultSize(width: ContentView.defaultWindowWidth, height: 400)
        // A real toolbar on every page, so the title bar keeps one height
        // through the Home <-> Sessions motion.
        .windowToolbarStyle(.unified)
        .commands {
            // Also hands openWindow/openSettings to the AppKit menu bar item.
            MenuBarActionBridge(checkForUpdates: { updaterController.checkForUpdates(nil) })
            SidebarCommands(coordinator: coordinator)
            HeresayCommands()
            #if DEBUG
            // The live video probe (docs/specs/video-subscriptions.md, Probe). Never in Release.
            CommandMenu("Debug") {
                Button("Video Probe\u{2026}") { VideoProbe.open(client: coordinator.zoomChatClient) }
                Button("People Video Probe\u{2026}") { PeopleVideoProbe.toggle(client: coordinator.zoomChatClient) }
            }
            #endif
        }

        Settings {
            SettingsView()
                .environmentObject(coordinator)
                .tint(Brand.green)
                .background(ShareableWindowAnchor())
        }

        // Sessions and the report are not scenes. They were windows, and
        // before that a sheet; Greenroom keeps a low profile, so they are
        // pages of the main window (CoordinatorController.MainPage, the video
        // editor too), which
        // grows to hold them and gives its size back on Back.

        // The menu bar icon is not a scene: MenuBarStatusItem (AppKit), so it keeps
        // answering after a Space switch.
    }
}
