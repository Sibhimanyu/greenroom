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
import os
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

    // MARK: Greenroom Rooms: the web app's tokens (server/short-link/site/app/app.css). Light only, so
    // one value each; the rooms window is light when macOS is dark (DESIGN.md, "Greenroom Rooms").

    static let ground = fixed(0xFFFFFF)
    static let surface = fixed(0xFFFFFF)
    /// `--soft2`, the sand behind tabs and quiet buttons.
    static let quiet = fixed(0xF5F2EC, increased: 0xEBE6DB)
    static let quietDeep = fixed(0xE8E1D5, increased: 0xD6CDBC)
    static let sketch = fixed(0xCDBFA6)
    static let line = fixed(0xE8E1D5, increased: 0x857C6B)
    /// The edge of an off switch and an empty box: at least 3:1 on white, sand and deep sand.
    static let controlLine = fixed(0x747D75, increased: 0x4A544C)
    static let ink = fixed(0x0E2416)
    static let ink2 = fixed(0x2B3A2F)
    static let muted = fixed(0x5A6A5E)
    static let placeholder = fixed(0x66706A, increased: 0x525C55)
    /// The one main action, and the chosen thing. `onAct` is what sits on it.
    static let act = fixed(0x00401C)
    static let onAct = fixed(0xFFFFFF)
    /// Fills only: live or on, and the head of the figure. Never text.
    static let live = fixed(0x78C000)
    static let liveSoft = fixed(0xEEF6DC)
    static let liveText = fixed(0x2F6118)
    /// Stop, and anything that destroys.
    static let red = fixed(0xB42318)
    static let redSoft = fixed(0xFEF3F2)
    /// The draining confirm press: the wait left, over what has run out. White reads on both.
    static let redFull = fixed(0x941A11)
    static let redDrained = fixed(0xC9453A)
    static let amber = fixed(0x96600A)
    static let amberSoft = fixed(0xFEF6E7)
    // Which room or which person. Never on, off, good or bad. `honey` is also the one inviting card.
    static let sage = fixed(0xCFDAAE)
    static let honey = fixed(0xEBC183)
    static let terracotta = fixed(0xE9A98B)
    static let oat = fixed(0xDCC9A7)
    static let wheat = fixed(0xF1DBAB)
    // The floor plan and the soft shadow under floating things.
    static let planWash = fixed(0x0E2416, alpha: 0.15)
    static let planWall = fixed(0x0E2416, alpha: 0.34)
    static let planFigure = fixed(0x00401C)
    static let shadow = fixed(0x5C3616, alpha: 0.28)
    // The island at the top of the screen: always black, so it reads as the notch growing.
    static let island = fixed(0x000000)
    static let islandMuted = fixed(0xFFFFFF, alpha: 0.7)
    static let islandButton = fixed(0xFFFFFF, alpha: 0.15)
    // What is inside the picture, the record button and the scrims.
    static let paper = fixed(0xFFFFFF)
    static let paperLine = fixed(0xE8E1D5)
    static let paperMuted = fixed(0x5A6A5E)
    static let deep = fixed(0x00401C)
    static let night = fixed(0x0E2416)
    /// Behind a picture that has not arrived.
    static let stageDark = fixed(0x1B2A20)
    /// The foot of a photo, so white words read on any picture.
    static let photoShade = fixed(0x08180E)
    static let paperSage = fixed(0xCFDAAE)
    static let paperHoney = fixed(0xEBC183)
    static let paperTerracotta = fixed(0xE9A98B)
    static let paperLime = fixed(0x78C000)
    static let paperOat = fixed(0xDCC9A7)
    static let tagScrim = fixed(0x0A180F, alpha: 0.78)
    static let sheetScrim = fixed(0x0A140D, alpha: 0.42)
    static let toastButton = fixed(0x7F8C82, alpha: 0.35)
    static let recordDot = fixed(0xFF6A5C)
    static let recordRed = fixed(0xB42318)
    /// The dot beside the time of a take.
    static let timeDot = fixed(0xD92D20)
    /// Zoom's own blue, for Zoom's mark only.
    static let zoomBlue = fixed(0x0B5CFF)
    static let screenFrame = fixed(0x1B211C)

    private static func rgb(_ hex: Int, _ alpha: Double) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: CGFloat(alpha))
    }

    private static func fixed(_ hex: Int, alpha: Double = 1) -> Color {
        Color(nsColor: rgb(hex, alpha))
    }

    /// Darker with Increase Contrast on.
    private static func fixed(_ hex: Int, increased: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { _ in
            rgb(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? increased : hex, 1)
        })
    }
}

private extension View {
    @ViewBuilder func heresayIfEnabled() -> some View {
        if AppIdentity.heresayEnabled { heresay() } else { self }
    }
}

@main
struct GreenroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// Kept, not watched: the scenes' own views watch these, and `Kept` publishes nothing. A change seen here makes
    /// SwiftUI lay the menu bar out again. A house rule holds it (RoomTopMenuTests).
    @StateObject private var kept = Kept()
    private var coordinator: CoordinatorController { kept.coordinator }
    /// One editor document for the life of the app, shown as a page of the main
    /// window (MainPage.editor), opened by the session page's Edit button.
    private var editor: EditorViewModel { kept.editor }

    @MainActor private final class Kept: ObservableObject {
        let coordinator = CoordinatorController()
        let editor = EditorViewModel()
    }

    /// Sparkle auto-updater: checks the appcast (SUFeedURL in Info.plist)
    /// every SUScheduledCheckInterval and offers "Install and Relaunch" -
    /// installed copies stop needing hand-delivered zips. Updates are
    /// EdDSA-verified against SUPublicEDKey, so only zips signed with our key
    /// install. Nothing installs unattended: SUAutomaticallyUpdate is
    /// deliberately unset, so an update is always an offer.
    /// UpdateGate refuses a scheduled check while a class is running - the
    /// interval in Info.plist says how often, the gate says when not.
    /// Nil while updates are off (AppIdentity): no Sparkle, no required-update screen.
    private let updaterController: SPUStandardUpdaterController? = AppIdentity.updatesEnabled
        ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: UpdateGate.shared, userDriverDelegate: nil)
        : nil

    init() {
        StartSteps.shared.reach("app")
        // First of all: the rooms list and every setting are read after this.
        if AppIdentity.current.takesOver { Self.takeOver() }
        // A room that never put its settings back (a crash, or a quit) does so before the coordinator reads them.
        RoomSettingsSnapshot.restoreAtLaunch(.standard)
        if let updater = updaterController {
            MandatoryUpdateScreen.shared.start { updater.checkForUpdates(nil) }
        }
        guard AppIdentity.heresayEnabled else { return }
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

    /// The first start over the Greenroom before rooms (Release only): Greenroom Rooms' data comes along once, and
    /// somebody who was set up gets the rooms first-run pages once.
    private static func takeOver(_ defaults: UserDefaults = .standard) {
        let rooms = AppIdentity.development
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let hadRooms = fm.fileExists(atPath: AppIdentity.supportFolder.appendingPathComponent(RoomLibrary.fileName).path)
        let owes = RoomsSetupProgress.owesUpdate(defaults, hadRooms: hadRooms)
        let outcome = RoomsImport(
            from: support.appendingPathComponent(rooms.supportFolderName, isDirectory: true), to: AppIdentity.supportFolder,
            roomsRecordings: fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(rooms.recordingsFolderName, isDirectory: true),
            roomsDomain: defaults.persistentDomain(forName: rooms.bundleID) ?? [:], defaults: defaults,
            roomsRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: rooms.bundleID).isEmpty }).run()
        if outcome != .nothing, outcome != .alreadyDone {
            Logger(subsystem: AppIdentity.bundleID, category: "takeover")
                .notice("Rooms import: \(String(describing: outcome), privacy: .public)")
        }
        if owes {
            let brought = fm.fileExists(atPath: AppIdentity.supportFolder.appendingPathComponent(RoomLibrary.fileName).path)
            RoomsSetupProgress.oweUpdate(defaults, roomsBrought: brought)
        }
    }

    /// The main window's root: the rooms interface when its switch is on (RoomsSurface), else everything as before.
    @ViewBuilder private var mainRoot: some View {
        if RoomsSurface.isOn {
            RoomsRoot()
                .environmentObject(coordinator)
                .environmentObject(editor)
                .tint(Brand.green)
                .heresayIfEnabled()
                #if DEBUG
                .background(DebugTourBridge(editor: editor))
                #endif
                .modifier(IntroducesHeresay(coordinator: coordinator))
        } else {
            ContentView()
                .environmentObject(coordinator)
                .environmentObject(editor)
                .tint(Brand.green)
                .heresayIfEnabled()
                // The launch: the mark plays over a frosted window, once.
                .background(LaunchSplashCover())
                // Only you see this window: a frosted background, opaque content.
                .background(FrostedWindow())
                #if DEBUG
                .background(DebugTourBridge(editor: editor))
                #endif
                .modifier(IntroducesHeresay(coordinator: coordinator))
        }
    }

    var body: some Scene {
        // Window (single, id-addressable), not WindowGroup: closing the
        // WindowGroup window destroyed it with NO recreation path - dock
        // reopen, the reopen Apple event, and "Show Greenroom" (which can
        // only order front an EXISTING window) all failed, leaving the
        // app running windowless (reproduced live). A Window scene
        // recreates via openWindow(id:) and dock reopen reliably.
        Window("Greenroom", id: "main") {
            mainRoot
        }
        // Derived from Home's two columns, not chosen - see
        // ContentView.minimumWindowWidth.
        .defaultSize(width: RoomsSurface.isOn ? RoomsLayout.window.width : ContentView.defaultWindowWidth,
                     height: RoomsSurface.isOn ? RoomsLayout.window.height : 400)
        // A real toolbar on every page, so the title bar keeps one height
        // through the Home <-> Sessions motion.
        .windowToolbarStyle(.unified)
        .commands {
            // Also hands openWindow/openSettings to the AppKit menu bar item.
            MenuBarActionBridge(checkForUpdates: { updaterController?.checkForUpdates(nil) })
            if !RoomsSurface.isOn { SidebarCommands(coordinator: coordinator) }
            // Command-comma: a page of the rooms window, never a window of its own.
            if RoomsSurface.isOn {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings\u{2026}") { RoomsSettingsDoor.open() }.keyboardShortcut(",")
                }
                CommandGroup(replacing: .help) {
                    Button("\(AppIdentity.appName) Help") { RoomsSettingsDoor.open(tab: "help") }
                }
            }
            if AppIdentity.heresayEnabled { HeresayCommands() }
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
