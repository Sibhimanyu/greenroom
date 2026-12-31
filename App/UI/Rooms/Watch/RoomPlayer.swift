//
//  RoomPlayer.swift
//  Greenroom Rooms
//
//  The Watch page's player: an AVPlayer, what it is doing, and the layer that shows its picture.
//

import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor final class RoomPlayer: ObservableObject {
    static let speeds: [Float] = [1, 1.25, 1.5, 2, 0.75]

    let player = AVPlayer()
    @Published private(set) var time = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var speed: Float = 1
    @Published private(set) var volume: Float = 1
    @Published private(set) var isMuted = false
    /// The file would not open.
    @Published private(set) var failed = false

    private var url: URL?
    /// When a file was asked for, until it is ready or has failed.
    private var openedAt: TimeInterval?

    /// The seconds it took, and "failed" when it did: the store writes it in the log.
    static let opened = Notification.Name("roomPlayerOpened")

    private func sayOpened(_ outcome: String) {
        guard let from = openedAt else { return }
        openedAt = nil
        NotificationCenter.default.post(name: Self.opened, object: nil,
                                        userInfo: ["seconds": ProcessInfo.processInfo.systemUptime - from, "outcome": outcome])
    }
    private var observer: Any?
    private var bag: Set<AnyCancellable> = []

    /// Loaded, not played: opening a recording must not start its sound.
    func load(_ file: URL?) {
        guard file != url else { return }
        stop()
        url = file
        guard let file else { return }
        openedAt = ProcessInfo.processInfo.systemUptime
        attach(AVPlayerItem(url: file))
    }

    /// An edited recording, made up of its changes.
    func show(_ item: AVPlayerItem) {
        stop()
        attach(item)
    }

    private func attach(_ item: AVPlayerItem) {
        player.replaceCurrentItem(with: item)
        player.defaultRate = speed
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
                                                  queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.time = now.seconds }
        }
        player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.isPlaying = $0 != .paused }.store(in: &bag)
        item.publisher(for: \.status).receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                if status == .failed { self?.failed = true; self?.sayOpened("failed") }
                if status == .readyToPlay { self?.sayOpened(""); self?.duration = max(0, item.duration.seconds.isFinite ? item.duration.seconds : 0) }
            }.store(in: &bag)
    }

    func stop() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        bag = []
        player.replaceCurrentItem(with: nil)
        url = nil
        time = 0; duration = 0; isPlaying = false; failed = false
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        if duration > 0 && time >= duration - 0.2 { seek(to: 0) }
        player.play()
    }

    func pause() { player.pause() }

    func seek(to seconds: Double) {
        let at = min(max(seconds, 0), duration)
        time = at
        player.seek(to: CMTime(seconds: at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(_ seconds: Double) { seek(to: time + seconds) }

    /// L: play, then faster each press.
    func faster() {
        guard isPlaying else { return play() }
        setSpeed(min(2, speed < 1.25 ? 1.25 : (speed < 1.5 ? 1.5 : 2)))
    }

    func nextSpeed() {
        let index = Self.speeds.firstIndex(of: speed) ?? 0
        setSpeed(Self.speeds[(index + 1) % Self.speeds.count])
    }

    private func setSpeed(_ value: Float) {
        speed = value
        player.defaultRate = value
        if isPlaying { player.rate = value }
    }

    func setVolume(_ value: Float) {
        volume = min(max(value, 0), 1)
        player.volume = volume
        setMuted(false)
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        player.isMuted = muted
    }
}

struct RoomPlayerPicture: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: LayerView, context: Context) { view.playerLayer.player = player }

    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            playerLayer.videoGravity = .resizeAspect
            wantsLayer = true
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            playerLayer.frame = bounds
        }
    }
}
