//
//  PresenterTiles.swift
//  Greenroom
//
//  The small live pictures on the presenter cards of the Screen row when several presenters are in (stage-webrtc S28). Each
//  connected presenter's newest picture (a standby page sends only 320 px at about 2 fps) is scaled to a thumbnail twice a
//  second, and only while somebody wants it (the console is on screen). The scaling runs off the main thread; a picture that has
//  not changed since last time is not scaled again.
//
import AppKit
import CoreImage
import Foundation

@MainActor
final class PresenterTiles: ObservableObject {
    static let shared = PresenterTiles()

    /// slot -> its newest thumbnail (320 px wide); a slot that left is dropped.
    @Published private(set) var images: [Int: CGImage] = [:]

    private var wanters: Set<String> = []
    private var task: Task<Void, Never>?
    private var seen: [Int: ObjectIdentifier] = [:]
    private static let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private static let width: CGFloat = 320

    func want(_ who: String, _ on: Bool) {
        if on { wanters.insert(who) } else { wanters.remove(who) }
        if wanters.isEmpty { task?.cancel(); task = nil; return }
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.look()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func look() async {
        let rtc = PresenterRTC.shared
        let slots = rtc.presenters.map(\.slot)
        if Set(images.keys) != Set(images.keys).intersection(slots) { images = images.filter { slots.contains($0.key) }; seen = seen.filter { slots.contains($0.key) } }
        guard slots.count >= 2 else { if !images.isEmpty { images = [:]; seen = [:] }; return }
        for slot in slots {
            guard let frame = rtc.latestFrame(slot: slot), seen[slot] != ObjectIdentifier(frame) else { continue }
            seen[slot] = ObjectIdentifier(frame)
            let made = await Task.detached(priority: .utility) { Self.scaled(frame) }.value
            if let made, !Task.isCancelled { images[slot] = made }
        }
    }

    nonisolated private static func scaled(_ source: CIImage) -> CGImage? {
        let extent = source.extent
        guard extent.width > 1, extent.height > 1, extent.width.isFinite else { return nil }
        let scale = min(1, width / extent.width)
        let small = source.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.createCGImage(small, from: CGRect(x: 0, y: 0, width: (extent.width * scale).rounded(), height: (extent.height * scale).rounded()))
    }
}
