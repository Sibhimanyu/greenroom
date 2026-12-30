//
//  RoomChatViewer.swift
//  Greenroom Rooms
//
//  A picture or video large, in a window of its own (our own capture leaves this app’s windows out). Escape and X close it. A video
//  starts when its play button is pressed, never by itself.
//

import AppKit
import AVKit
import SwiftUI

/// A player with what feeds it, so a video in memory keeps playing.
final class RoomChatPlayer: AVPlayer {
    private var held: RoomChatAsset?

    static func make(_ asset: RoomChatAsset) -> RoomChatPlayer {
        let player = RoomChatPlayer()
        player.held = asset
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset.asset))
        return player
    }
}

@MainActor final class RoomChatViewer: NSObject, NSWindowDelegate {
    private final class Panel: RoomsMadePanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
    }
    private var panel: Panel?
    private var player: RoomChatPlayer?

    func show(_ media: RoomChatMedia, _ content: RoomChatContent, files: RoomChatFiles) {
        close()
        guard media.kind != .file else { return }
        var image: NSImage?
        if media.kind == .picture { image = content.bytes.flatMap(NSImage.init(data:)) }
        if media.kind == .video { player = RoomChatPlayer.make(files.asset(for: content, type: media.type)) }
        let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let natural = CGSize(width: media.width ?? Int(image?.size.width ?? 960),
                             height: media.height ?? Int(image?.size.height ?? 540))
        let scale = min(screen.width * 0.8 / max(natural.width, 1), screen.height * 0.8 / max(natural.height, 1), 1)
        let size = CGSize(width: max(natural.width * scale, 360), height: max(natural.height * scale, 260))
        let frame = CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                           width: size.width, height: size.height)
        let panel = RoomsWindows.make(Panel.self, .mediaViewer, contentRect: frame,
                                      styleMask: [.titled, .closable, .resizable, .fullSizeContentView])
        panel.title = media.kind == .picture ? "Picture" : "Video"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.backgroundColor = .black
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: RoomChatLargeView(image: image, player: player))
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    func close() { panel?.close() }

    func windowWillClose(_ notification: Notification) {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        panel?.contentView = nil
        panel = nil
    }
}

private struct RoomChatLargeView: View {
    let image: NSImage?
    let player: RoomChatPlayer?

    var body: some View {
        ZStack {
            Color.black
            if let player { RoomChatPlayerView(player: player) }
            if let image {
                Image(nsImage: image).resizable().scaledToFit().accessibilityLabel("Picture")
            }
        }
    }
}
