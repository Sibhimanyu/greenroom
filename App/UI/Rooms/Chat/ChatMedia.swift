//
//  ChatMedia.swift
//  Greenroom Rooms
//
//  A picture or video in its line (drawn, its own shape; a press opens it large, a video plays where it is), and what
//  waits over the box to go with Send.
//

import AVKit
import SwiftUI

/// The system's player with its inline controls.
struct RoomChatPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) { view.player = player }
}

struct RoomChatMediaView: View {
    let line: RoomChatLine
    let file: RoomChatFile
    let media: RoomChatMedia
    let actions: RoomActions?
    @State private var player: AVPlayer?

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }
    private var gone: Bool { file.local == nil && file.data == nil }
    private var word: String { media.kind == .video ? "video" : "picture" }

    var body: some View {
        let size = RoomChatMediaRules.drawn(media, width: 240)
        VStack(alignment: line.mine ? .trailing : .leading, spacing: RoomsSpace.x1) {
            if !line.text.isEmpty {
                Text(RoomChatRules.linked(line.text)).font(.rooms(.body)).foregroundStyle(Brand.ink)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            picture(size)
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .overlay {
                    if line.privateWith != nil { shape.strokeBorder(Brand.amber, lineWidth: 1.5) }
                }
            under
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
        .onChange(of: gone) { _, gone in if gone { player = nil } }
    }

    @ViewBuilder private func picture(_ size: CGSize) -> some View {
        if let player {
            RoomChatPlayerView(player: player)
        } else {
            ZStack {
                Brand.quiet
                if let poster = file.poster {
                    RoomsFilledPicture(Image(decorative: poster, scale: 2))
                        .frame(width: size.width, height: size.height)
                }
                switch file.state {
                case .offered:
                    over(media.kind == .video ? "play.fill" : "arrow.down", "Get the \(word)") {
                        actions?.chatOpenFile(line.id)
                    }
                case .busy(let percent) where !line.mine:
                    percentWords(percent)
                default:
                    if gone {
                        Text(RoomChatMediaRules.goneWords).font(.rooms(.small)).foregroundStyle(Brand.muted)
                    } else if media.kind == .video {
                        over("play.fill", "Play video") {
                            player = actions?.chatPlayer(line.id) as? AVPlayer
                            player?.play()
                        }
                    } else {
                        Button { actions?.chatOpenFile(line.id) } label: { Color.clear.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open picture from \(line.mine ? "you" : line.name)")
                    }
                }
                if media.kind == .video, let seconds = media.seconds {
                    Text(RoomChatMediaRules.length(seconds)).font(.rooms(.small, weight: 700))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func over(_ icon: String, _ spoken: String, press: @escaping () -> Void) -> some View {
        Button(action: press) {
            RoomsIcon(icon).foregroundStyle(Brand.onAct)
                .frame(width: 44, height: 44)
                .background(Brand.ink, in: Circle())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
    }

    private func percentWords(_ percent: Int) -> some View {
        Text("\(percent)%").font(.rooms(.body, .semibold)).foregroundStyle(Brand.ink)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Brand.surface, in: Capsule())
    }

    @ViewBuilder private var under: some View {
        HStack(spacing: RoomsSpace.x2) {
            switch file.state {
            case .busy(let percent):
                Text("\(line.mine ? "Sending" : "Getting"), \(percent)%").font(.rooms(.small)).roomsQuietWords()
                RoomsLinkButton("Cancel") { actions?.chatCancelFile(line.id) }
                    .accessibilityLabel("Cancel the \(word)")
            case .failed(let why):
                Text(why).font(.rooms(.small, .semibold)).foregroundStyle(Brand.red)
                    .fixedSize(horizontal: false, vertical: true)
                if line.mine && !gone {
                    RoomsLinkButton("Try again") { actions?.chatRetryFile(line.id) }
                }
            // Save and Show in Finder stand beside it, with Reply (`RoomChatMediaSave`).
            case .saved, .offered, .sent: EmptyView()
            }
        }
    }
}

/// Beside a picture or video, never under it: a white pill there read as the next message. Always seen, unlike Reply.
struct RoomChatMediaSave: View {
    let line: RoomChatLine
    let actions: RoomActions

    var body: some View {
        if let file = line.file, let media = file.media, media.kind != .file {
            let word = media.kind == .video ? "video" : "picture"
            switch file.state {
            case .saved: button("folder", "Show in Finder") { actions.chatShowFile(line.id) }
            case .offered, .sent:
                if !line.mine { button("square.and.arrow.down", "Save the \(word)") { actions.chatSaveFile(line.id) } }
            case .busy, .failed: EmptyView()
            }
        }
    }

    private func button(_ icon: String, _ words: String, press: @escaping () -> Void) -> some View {
        Button(action: press) {
            RoomsIcon(icon, small: true).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Brand.muted)
        .roomsTip(words)
        .accessibilityLabel(words)
    }
}

/// What goes with the next Send, each with an X.
struct RoomChatPendingStrip: View {
    let files: [RoomChatPending]
    let drop: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: RoomsSpace.x2) {
                ForEach(files) { one in
                    ZStack {
                        Brand.surface
                        if let poster = one.poster {
                            RoomsFilledPicture(Image(decorative: poster, scale: 2))
                        } else {
                            VStack(spacing: 2) {
                                RoomsIcon(one.kind == .video ? "film" : "doc", small: true)
                                Text(one.name).font(.rooms(.small)).lineLimit(1).truncationMode(.middle)
                            }
                            .padding(4)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button { drop(one.id) } label: {
                            RoomsIcon(RoomsSymbol.close, small: true).foregroundStyle(Brand.onAct)
                                .frame(width: 22, height: 22)
                                .background(Brand.ink, in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(2)
                        .accessibilityLabel("Remove \(one.name)")
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(one.name)
                }
            }
        }
        .frame(height: 64)
        .environment(\.roomsOnCard, false)
    }
}

/// Command-V with a picture or a file on the pasteboard, while the box is being typed in.
struct RoomChatPaste: ViewModifier {
    let active: Bool
    let paste: () -> Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { _, active in
                remove()
                guard active else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                          event.charactersIgnoringModifiers?.lowercased() == "v", paste() else { return event }
                    return nil
                }
            }
            .onDisappear { remove() }
    }

    private func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
