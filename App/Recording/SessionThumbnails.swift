//
//  SessionThumbnails.swift
//  Greenroom
//
//  A frame of each recording for the Sessions grid, and how long it runs.
//
//  Taken 10% in rather than at the start: the first frames of a class are the
//  camera warming up and a teacher reaching for the mouse, and a grid of those
//  all look the same. A tenth of the way in, the slides are up.
//
//  Cached twice. In memory for the life of the window, and as a small JPEG in
//  ~/Library/Caches keyed by the file's path, size and modification date - so
//  a recording that is replaced gets a new picture, and opening Sessions
//  tomorrow does not decode forty hour-long videos again. The cache is only a
//  cache: delete it and every picture comes back on the next open.
//
import AppKit
import AVFoundation
import CryptoKit

@MainActor
final class SessionThumbnails: ObservableObject {

    static let shared = SessionThumbnails()

    @Published private(set) var images: [URL: NSImage] = [:]
    @Published private(set) var durations: [URL: Double] = [:]
    /// What each URL was asked for: its size and date then. A file asked for
    /// while it was still being written (an export finishing) read as nothing,
    /// and was never asked again, so the edit showed no picture or length
    /// (owner, 2026-11-24). A changed file is asked again.
    private var asked: [URL: String] = [:]

    /// What came of looking at one file.
    enum Made {
        /// Still being written: no picture yet. `retry` looks again by itself.
        case writing
        /// As it was when last made.
        case unchanged
        case made(signature: String, image: NSImage?, duration: Double?)
    }

    typealias Look = @Sendable (URL, _ known: String?) async -> Made

    private let atOnce: Int
    private let keep: Int
    private let idle: TimeInterval
    private let retry: TimeInterval
    private let look: Look
    /// Waiting to be looked at: the last asked is taken first, being what is on screen now.
    private var queue: [URL] = []
    private var looking: Set<URL> = []
    private var running = 0
    private var askedAt: [URL: Date] = [:]
    private var pressure: DispatchSourceMemoryPressure?

    /// At most `keep` pictures are held, unless more than that are being asked for.
    init(atOnce: Int = 3, keep: Int = 120, idle: TimeInterval = 5, retry: TimeInterval = 2, look: Look? = nil) {
        self.atOnce = atOnce
        self.keep = keep
        self.idle = idle
        self.retry = retry
        self.look = look ?? { url, known in await Self.lookAt(url, known: known) }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.letGo() } }
        source.activate()
        pressure = source
    }

    /// The picture for a recording, asking for it if it is not known yet.
    /// Nil until it arrives, and forever for a file nothing can decode - the
    /// card draws its kind's glyph instead. Nothing on disk is touched here.
    func image(for url: URL) -> NSImage? {
        request(url)
        return images[url]
    }

    func duration(for url: URL) -> Double? {
        request(url)
        return durations[url].flatMap { $0 > 0 ? $0 : nil }
    }

    /// Memory is short: every picture goes, and comes back from the small file on disk when asked again.
    func letGo() {
        for url in images.keys { asked[url] = nil }
        askedAt = [:]
        images = [:]
    }

    private func request(_ url: URL) {
        let now = Date()
        // Asked on every redraw: the disk is looked at no more than once a second.
        if let last = askedAt[url], now.timeIntervalSince(last) < 1 { return }
        askedAt[url] = now
        guard !looking.contains(url) else { return }
        looking.insert(url)
        queue.append(url)
        pump()
    }

    private func pump() {
        while running < atOnce, let url = queue.popLast() {
            running += 1
            let known = asked[url]
            let look = look
            Task.detached(priority: .utility) {
                let made = await look(url, known)
                await MainActor.run { self.take(made, for: url) }
            }
        }
    }

    private func take(_ made: Made, for url: URL) {
        running -= 1
        looking.remove(url)
        switch made {
        case .unchanged: break
        case .writing:
            let wait = retry
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                self?.askedAt[url] = nil
                self?.request(url)
            }
        case let .made(signature, image, duration):
            asked[url] = signature
            if let image {
                images[url] = image
                trim()
            }
            // Zero, not nil, for a file that would not open.
            durations[url] = duration ?? 0
        }
        pump()
    }

    /// The pictures not asked for in a while go first.
    private func trim() {
        guard images.count > keep else { return }
        let now = Date()
        let old = images.keys.filter { now.timeIntervalSince(askedAt[$0] ?? .distantPast) >= idle }
            .sorted { (askedAt[$0] ?? .distantPast) < (askedAt[$1] ?? .distantPast) }
        for url in old.prefix(images.count - keep) {
            images[url] = nil
            asked[url] = nil
        }
    }

    // MARK: Looking at a file (off the main thread)

    private nonisolated static func lookAt(_ url: URL, known: String?) async -> Made {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try? fresh.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = values?.contentModificationDate
        let signature = "\(values?.fileSize ?? -1)|\(modified?.timeIntervalSince1970 ?? 0)"
        if signature == known { return .unchanged }
        // This run is recording into it, or something wrote to it a moment ago.
        if let marker = TakeMarkerStore.read(in: url.deletingLastPathComponent()),
           marker.file == url.lastPathComponent, marker.pid == ProcessInfo.processInfo.processIdentifier {
            return .writing
        }
        if let modified, abs(modified.timeIntervalSinceNow) < 1.5 { return .writing }
        let made = await make(url)
        return .made(signature: signature, image: made.image, duration: made.duration)
    }

    /// The picture that goes into a cloud package beside the recording (`poster.jpg`): the same frame the Sessions grid shows
    /// (10% in, at most 640 px wide), as a JPEG. Nil for a file nothing can decode.
    nonisolated static func posterJPEG(for url: URL) async -> Data? {
        let made = await make(url)
        guard let image = made.image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.75])
    }

    // MARK: Making one

    private nonisolated static func make(_ url: URL) async -> (image: NSImage?, duration: Double?) {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration))?.seconds
        let cached = cacheURL(for: url)
        if let cached, let image = NSImage(contentsOf: cached) {
            return (image, duration)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 360)
        // Near enough is fine for a thumbnail, and exact seeks into a long
        // H.264 file decode from the previous keyframe for no visible gain.
        generator.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        let at = CMTime(seconds: max(0, (duration ?? 0) * 0.1), preferredTimescale: 600)
        guard let frame = try? await generator.image(at: at).image else { return (nil, duration) }
        let image = NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
        if let cached {
            let rep = NSBitmapImageRep(cgImage: frame)
            if let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) {
                try? FileManager.default.createDirectory(at: cached.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? jpeg.write(to: cached, options: .atomic)
            }
        }
        return (image, duration)
    }

    /// Where a recording's picture is kept. Nil when the file cannot be read.
    private nonisolated static func cacheURL(for url: URL) -> URL? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }
        let key = "\(url.path)|\(values.fileSize ?? 0)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return caches
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? AppIdentity.bundleID)
            .appendingPathComponent("SessionThumbnails")
            .appendingPathComponent(String(digest.prefix(32)) + ".jpg")
    }
}
