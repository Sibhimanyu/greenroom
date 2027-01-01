//
//  LabStream.swift
//
//  Plays a recording from WorkDrive without downloading it (docs/specs/lab-web.md LW10). The player is given addresses of
//  its own (`labstream://r/<number>.mp4`); this answers them by asking Lab's signed file route for ranges. So the signed
//  address, which holds a ticket, is never handed to AVFoundation, never in a log of its, and never on disk: the requests
//  go through an ephemeral session with no cache. A ticket that ran out is asked for again; "too many at once" is waited out.
//
import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// One media file of a recording: its signed path on Lab's server, and what it is.
struct LabStreamFile: Equatable {
    var address: String
    var mime: String
}

/// The bytes, a range at a time. No AVFoundation here, so the tests drive it with a fake transport.
actor LabStreamFetcher {
    /// The server gives at most 32 MB an answer; small pieces start sooner and are cheaper to drop at a seek.
    static let pieceBytes = 1 << 20
    /// The server allows 6 streams a person.
    static let atOnce = 4

    enum Failure: Error, Equatable { case badAddress, refused(Int), short }

    private var files: [String: LabStreamFile]
    private let origin: String
    private let transport: ServiceTransport
    /// New addresses, when a ticket ran out: the same names, freshly signed.
    private let renew: (@Sendable () async throws -> [String: LabStreamFile])?
    private let pause: @Sendable (TimeInterval) async -> Void
    private var lengths: [String: Int] = [:]
    private var running = 0
    private var queue: [CheckedContinuation<Void, Never>] = []
    private var renewing: Task<Void, Error>?

    init(files: [String: LabStreamFile], origin: String, transport: ServiceTransport = URLSessionServiceTransport(timeout: 60),
         renew: (@Sendable () async throws -> [String: LabStreamFile])? = nil,
         pause: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.files = files; self.origin = origin; self.transport = transport; self.renew = renew; self.pause = pause
    }

    func mime(of name: String) -> String? { files[name]?.mime }

    func length(of name: String) async throws -> Int {
        if let n = lengths[name] { return n }
        _ = try await bytes(of: name, 0, 2)
        guard let n = lengths[name] else { throw Failure.short }
        return n
    }

    /// `count` bytes from `offset`, fewer only at the end of the file.
    func bytes(of name: String, _ offset: Int, _ count: Int) async throws -> Data {
        await enter()
        defer { leave() }
        var renewed = false
        var tries = 0
        while true {
            try Task.checkCancellation()
            guard let file = files[name], let url = LabRecordingsClient.signed(file.address, origin: origin) else { throw Failure.badAddress }
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("bytes=\(offset)-\(offset + max(1, count) - 1)", forHTTPHeaderField: "Range")
            let (data, response) = try await transport.send(request)
            switch response.statusCode {
            case 206:
                if let total = Self.total(response.value(forHTTPHeaderField: "Content-Range")) { lengths[name] = total }
                return data
            case 403 where !renewed && renew != nil:
                renewed = true
                try await refresh()
            case 429 where tries < 8:
                tries += 1
                await pause(min(5, Double(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 1))
            default:
                throw Failure.refused(response.statusCode)
            }
        }
    }

    /// "bytes 0-1/12345" -> 12345.
    static func total(_ contentRange: String?) -> Int? {
        guard let tail = contentRange?.split(separator: "/").last else { return nil }
        return Int(tail)
    }

    private func refresh() async throws {
        if let renewing { return try await renewing.value }
        guard let renew else { return }
        let task = Task { let fresh = try await renew(); self.adopt(fresh) }
        renewing = task
        defer { renewing = nil }
        try await task.value
    }

    private func adopt(_ fresh: [String: LabStreamFile]) { files.merge(fresh) { _, new in new } }

    private func enter() async {
        if running < Self.atOnce { running += 1; return }
        await withCheckedContinuation { queue.append($0) }
    }

    private func leave() {
        if queue.isEmpty { running -= 1 } else { queue.removeFirst().resume() }
    }
}

/// AVFoundation's side. Keep it while the player that uses its assets lives: the assets hold it weakly.
final class LabStreamLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "labstream"
    let fetcher: LabStreamFetcher
    private let queue = DispatchQueue(label: "lab.stream")
    private var jobs: [ObjectIdentifier: Task<Void, Never>] = [:]   // on `queue`

    init(fetcher: LabStreamFetcher) { self.fetcher = fetcher }

    deinit { jobs.values.forEach { $0.cancel() } }

    /// The player's address of one of the fetcher's files. It says nothing about where the file is.
    static func url(name: String) -> URL { URL(string: "\(scheme)://r/\(name)")! }

    static func name(of url: URL) -> String? { url.scheme == scheme ? url.lastPathComponent : nil }

    func asset(_ url: URL) -> AVURLAsset {
        let asset = AVURLAsset(url: url)
        if url.scheme == Self.scheme { asset.resourceLoader.setDelegate(self, queue: queue) }
        return asset
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = request.request.url, let name = Self.name(of: url) else { return false }
        let key = ObjectIdentifier(request)
        jobs[key] = Task { [fetcher, queue, weak self] in
            do {
                if let info = request.contentInformationRequest {
                    let total = try await fetcher.length(of: name)
                    let mime = await fetcher.mime(of: name) ?? "video/mp4"
                    info.contentType = (UTType(mimeType: mime) ?? .mpeg4Movie).identifier
                    info.contentLength = Int64(total)
                    info.isByteRangeAccessSupported = true
                }
                if let wanted = request.dataRequest {
                    var at = Int(wanted.currentOffset)
                    let total = try await fetcher.length(of: name)
                    let end = wanted.requestsAllDataToEndOfResource ? total : min(total, Int(wanted.requestedOffset) + wanted.requestedLength)
                    while at < end {
                        try Task.checkCancellation()
                        let piece = try await fetcher.bytes(of: name, at, min(LabStreamFetcher.pieceBytes, end - at))
                        guard !piece.isEmpty else { throw LabStreamFetcher.Failure.short }
                        wanted.respond(with: piece)
                        at += piece.count
                    }
                }
                if !Task.isCancelled { request.finishLoading() }
            } catch {
                // The error given to AVFoundation says nothing of the address.
                if !Task.isCancelled { request.finishLoading(with: URLError(.cannotLoadFromNetwork)) }
            }
            queue.async { self?.jobs[key] = nil }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        jobs.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }
}
