//
//  PresenterThumbnail.swift
//  Greenroom
//
//  The small live picture of the presenter's screen (2026-12-17): the Stage console's Screen row draws it on the presenter's
//  card, and the co-host service uploads it (as `slide-presenter`) so the co-host page shows the same picture before anyone
//  switches to it. One maker for both, so the picture is read and scaled once.
//
//  It works only while somebody wants it (`want`): the console is on screen, or a co-host is in. It looks at the feed once a
//  second, and makes a new thumbnail at most every `CoHostRules.presenterThumbInterval` seconds, only when the feed's picture
//  moved (`CoHostRules.presenterThumbStep`). The scaling runs off the main thread.
//
import AppKit
import CoreImage
import Foundation

@MainActor
final class PresenterThumbnail: ObservableObject {
    static let shared = PresenterThumbnail()

    /// The newest thumbnail (320 px wide), nil while there is no presenter picture.
    @Published private(set) var image: CGImage?

    private var wanters: Set<String> = []
    private var task: Task<Void, Never>?
    private var lastSeq: UInt64?
    private var lastAt: TimeInterval?
    private static let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

    /// `who` wants the thumbnail kept fresh (or no longer does). Nobody wanting it stops the loop: no CPU.
    func want(_ who: String, _ on: Bool) {
        if on { wanters.insert(who) } else { wanters.remove(who) }
        if wanters.isEmpty { task?.cancel(); task = nil; return }
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.look()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func look() async {
        let picture = PresentationFeed.shared.presenterPicture()
        let now = ProcessInfo.processInfo.systemUptime
        let step = CoHostRules.presenterThumbStep(wanted: !wanters.isEmpty, hasPicture: picture.image != nil, haveThumb: image != nil,
                                                  seq: picture.seq, lastSeq: lastSeq, lastAt: lastAt, now: now)
        switch step {
        case .wait: return
        case .clear:
            image = nil; lastSeq = nil; lastAt = nil
        case .make:
            guard let source = picture.image else { return }
            lastSeq = picture.seq; lastAt = now
            let made = await Task.detached(priority: .utility) { Self.scaled(source) }.value
            if let made, !Task.isCancelled { image = made }
        }
    }

    nonisolated private static func scaled(_ source: CIImage) -> CGImage? {
        let extent = source.extent
        guard extent.width > 1, extent.height > 1, extent.width.isFinite else { return nil }
        let scale = CoHostRules.thumbWidth / extent.width
        let small = source.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.createCGImage(small, from: CGRect(x: 0, y: 0, width: (extent.width * scale).rounded(), height: (extent.height * scale).rounded()))
    }
}
