// Every page and state of the setup, on sample values. The camera picture is a drawn stand-in.
import SwiftUI

private let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")

private struct StandIn: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            Brand.sketch
            VStack(spacing: -4) {
                Circle().fill(Brand.ink2).frame(width: 74, height: 74)
                UnevenRoundedRectangle(topLeadingRadius: 80, topTrailingRadius: 80).fill(Brand.act).frame(width: 190, height: 86)
            }
        }
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    let devices = RoomsSetupDevices(cameraName: "FaceTime HD Camera", cameras: [], micName: "MacBook Pro Microphone", mics: [])
    let meter = RoomsSettingsMeter()
    meter.level = 0.55

    @MainActor func page(_ name: String, _ page: RoomsSetupPage, picture: Bool = false,
              progress change: (inout RoomsSetupProgress) -> Void = { _ in },
              facts set: (inout RoomsSetupFacts) -> Void = { _ in }) {
        var facts = RoomsSetupFacts()
        set(&facts)
        var progress = RoomsSetupProgress()
        progress.page = page
        change(&progress)
        let flow = RoomsSetupFlow(progress: progress, facts: facts)
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            for dark in [false, true] {
                let suffix = (dark ? "-dark" : "") + (size == RoomsLayout.window ? "" : "-small")
                let view = RoomsSetupView(flow: flow, name: "Maya\u{2019}s room", devices: devices, meter: meter,
                                          picture: picture ? AnyView(StandIn()) : nil)
                RoomsRender.write(AnyView(view), size: size, dark: dark, to: out.appendingPathComponent(name + suffix + ".png"))
            }
        }
    }
    let maya = RoomsSettingsValues.Account.signedIn(name: "Maya Rao", email: "maya@example.com")
    @MainActor func allowed(_ f: inout RoomsSetupFacts) { f.camera = .allowed; f.mic = .allowed; f.cameraProof = .proven; f.micProof = .proven }

    page("1-hello", .hello)
    page("2-camera-ask", .camera)
    page("2-camera-asking", .camera) { $0.asking = true }
    page("2-camera-live", .camera, picture: true) { allowed(&$0) }
    page("2-camera-starting", .camera) { $0.camera = .allowed; $0.mic = .allowed }
    page("2-camera-refused", .camera) { $0.camera = .denied }
    page("2-mic-refused", .camera) { $0.camera = .allowed; $0.mic = .denied }
    page("2-camera-broken", .camera) { $0.camera = .allowed; $0.mic = .allowed; $0.cameraProof = .waiting(seconds: 99) }
    page("2-camera-none", .camera) { $0.camera = .allowed; $0.mic = .allowed; $0.noCamera = true }
    page("3-screen-ask", .screen) { allowed(&$0) }
    page("3-screen-reopen", .screen, progress: { $0.askedScreen = true })
    page("3-screen-allowed", .screen) { $0.screen = true }
    page("4-signin", .signIn, progress: { $0.skipped = [.screen] }) { allowed(&$0) }
    page("4-signin-code", .signIn) { $0.account = .signingIn(code: "KXQ-482") }
    page("4-signin-problem", .signIn) { $0.account = .signedOut(problem: "That code ran out. Press Sign in for a new one.") }
    page("4-signin-done", .signIn) { $0.account = maya }
    page("5-zoom-signedout", .zoom) { $0.zoomOffered = true }
    page("5-zoom-ask", .zoom) { $0.zoomOffered = true; $0.account = maya }
    page("5-zoom-done", .zoom) { $0.zoomOffered = true; $0.account = maya; $0.zoomConnected = true }
    page("6-name", .name, progress: { $0.skipped = [.screen, .signIn] }) { allowed(&$0) }
    page("6-name-zoom", .name) { $0.zoomOffered = true }
    page("7-again", .name, progress: { $0.again = true }) { allowed(&$0); $0.screen = true; $0.account = maya }
    page("7-again-hello", .hello, progress: { $0.again = true }) { allowed(&$0); $0.screen = true }
    // Where it is opened again from: Settings, at its foot.
    for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
        let view = RoomsSettingsView(values: .sample, actions: RoomsSettingsActions(), meter: meter,
                                     picture: { AnyView(StandIn()) })
        RoomsRender.write(AnyView(view), size: size, dark: false,
                          to: out.appendingPathComponent("8-settings" + (size == RoomsLayout.window ? "" : "-small") + ".png"))
    }
    exit(0)
}
