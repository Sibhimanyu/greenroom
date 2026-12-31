// Settings with remembered phone cameras, with none, and the question "Forget" asks.
import SwiftUI

private let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    let phones = RoomRememberedPhone.list([WifiPairedDevice(id: "a", device: "iPhone", kind: .phone),
                                           WifiPairedDevice(id: "b", device: "iPhone", kind: .phone),
                                           WifiPairedDevice(id: "c", device: "Android", kind: .phone)])
    func page(_ list: [RoomRememberedPhone], asks: Bool = false) -> AnyView {
        AnyView(RoomsSettingsSample()
            .environment(\.roomsPhones, RoomsPhones(list: list))
            .overlay { if asks { RoomsDialog(list[0].forgetPrompt) { _ in } } })
    }
    let tall = CGSize(width: RoomsLayout.window.width, height: 1000)
    for (name, size, view) in [("settings", RoomsLayout.window, page(phones)),
                               ("settings-tall", tall, page(phones)),
                               ("settings-none", tall, page([])),
                               ("settings-smallest", RoomsLayout.smallestWindow, page(phones)),
                               ("settings-smallest-none", RoomsLayout.smallestWindow, page([])),
                               ("forget", RoomsLayout.window, page(phones, asks: true))] {
        RoomsRender.write(view, size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }
    exit(0)
}
