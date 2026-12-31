// The phone camera card (day 28): with the room's page, with the old camera page, and with the firewall in the way.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let room = "https://greenroom.example/room/#0123456789abcdef0123456789abcdef&phone=fedcba9876543210fedcba9876543210"
    let old = "https://192.168.1.20:8443/?t=0123456789abcdef"
    let waiting = "Waiting for your phone\u{2026}"
    for (name, url, isRoom, help, firewall, dark) in [
        ("room-page", room, true, "Same Wi-Fi as this Mac. Point its camera at the code. Each code lets one phone in.", false, false),
        ("camera-page-firewall", old, false, "Scan with your phone\u{2019}s camera. Your phone will warn about the connection once. Both on the same Wi-Fi.", true, false)] {
        RoomsRender.write(AnyView(ZStack {
            Color.black.opacity(0.28)
            RoomsPhoneCard(url: url, isRoomPage: isRoom, status: waiting, help: help, closeTitle: "Cancel",
                           newCodeTitle: "New code", firewallInTheWay: firewall, done: {}, newCode: {}, openFirewall: {})
        }.frame(maxWidth: .infinity, maxHeight: .infinity)), size: CGSize(width: 520, height: 660), dark: dark,
                          to: out.appendingPathComponent("\(name).png"))
    }
}
