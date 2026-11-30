//
//  CrashIPS.swift
//  Greenroom
//
//  Reads the crash report macOS writes to ~/Library/Logs/DiagnosticReports
//  (Greenroom-<date>.ips): one JSON header line, then one JSON body. Takes out
//  what a developer needs first: the exception and signal, the abort message,
//  the crashed thread's top frames and, when there is one, where an Objective-C
//  exception was thrown. The file may be missing (a force quit or a kill leaves
//  none), so every caller treats this as optional.
//
//  Pure: Foundation only, tested directly. Spec: docs/specs/crash-reports.md R2.
//
import Foundation

struct CrashDigest: Equatable {
    var appVersion: String?
    var build: String?
    var capturedAt: Date?
    var launchedAt: Date?
    var pid: Int?
    var exceptionType: String?
    var signal: String?
    var termination: String?
    var abortMessages: [String] = []
    var crashedThread: String?
    /// "0  libsystem_kernel.dylib  __pthread_kill + 8", top of the stack first.
    var frames: [String] = []
    /// Where an Objective-C exception was thrown, when the report has it.
    var exceptionFrames: [String] = []
    /// The app binary's build id, so frames with no symbol can be symbolicated.
    var appImageUUID: String?
}

enum CrashIPS {
    static let frameLimit = 15
    static let exceptionFrameLimit = 10

    /// macOS writes "2026-11-26 01:34:16.7378 +0530"; the header has two decimals.
    static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss.SSSS Z", "yyyy-MM-dd HH:mm:ss.SS Z", "yyyy-MM-dd HH:mm:ss.S Z", "yyyy-MM-dd HH:mm:ss Z"] {
            f.dateFormat = format
            if let d = f.date(from: text) { return d }
        }
        return nil
    }

    static func parse(_ text: String) -> CrashDigest? {
        func json(_ s: Substring) -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
        }
        var header: [String: Any] = [:]
        var body: [String: Any]?
        if let newline = text.firstIndex(of: "\n") {
            header = json(text[..<newline]) ?? [:]
            body = json(text[text.index(after: newline)...])
        }
        if body == nil { body = json(Substring(text)) }
        guard let body else { return nil }

        var d = CrashDigest()
        func nonEmpty(_ v: Any?) -> String? { (v as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let bundle = body["bundleInfo"] as? [String: Any]
        d.appVersion = nonEmpty(header["app_version"]) ?? nonEmpty(bundle?["CFBundleShortVersionString"])
        d.build = nonEmpty(header["build_version"]) ?? nonEmpty(bundle?["CFBundleVersion"])
        d.capturedAt = parseDate(body["captureTime"] as? String) ?? parseDate(header["timestamp"] as? String)
        d.launchedAt = parseDate(body["procLaunch"] as? String)
        d.pid = body["pid"] as? Int
        let exception = body["exception"] as? [String: Any]
        d.exceptionType = nonEmpty(exception?["type"])
        d.signal = nonEmpty(exception?["signal"])
        d.termination = nonEmpty((body["termination"] as? [String: Any])?["indicator"])
        if let asi = body["asi"] as? [String: Any] {
            for key in asi.keys.sorted() {
                if let lines = asi[key] as? [String] { d.abortMessages += lines } else if let one = asi[key] as? String { d.abortMessages.append(one) }
            }
        }

        let images = body["usedImages"] as? [[String: Any]] ?? []
        func imageName(_ i: Int?) -> String {
            guard let i, images.indices.contains(i) else { return "?" }
            let image = images[i]
            if let n = nonEmpty(image["name"]) { return n }
            if let p = nonEmpty(image["path"]) { return (p as NSString).lastPathComponent }
            return "?"
        }
        func describe(_ frames: [[String: Any]], limit: Int) -> [String] {
            frames.prefix(limit).enumerated().map { index, frame in
                let image = imageName(frame["imageIndex"] as? Int)
                if let symbol = nonEmpty(frame["symbol"]) {
                    let plus = (frame["symbolLocation"] as? Int).map { " + \($0)" } ?? ""
                    return "\(index)  \(image)  \(symbol)\(plus)"
                }
                let offset = (frame["imageOffset"] as? Int).map { "+\($0)" } ?? "?"
                return "\(index)  \(image)  \(offset)"
            }
        }

        let procName = nonEmpty(body["procName"])
        if let procName { d.appImageUUID = images.first(where: { ($0["name"] as? String) == procName })?["uuid"] as? String }

        let threads = body["threads"] as? [[String: Any]] ?? []
        let at = body["faultingThread"] as? Int
        if let at, threads.indices.contains(at) {
            let thread = threads[at]
            d.crashedThread = nonEmpty(thread["name"]) ?? nonEmpty(thread["queue"]) ?? "thread \(at)"
            d.frames = describe(thread["frames"] as? [[String: Any]] ?? [], limit: frameLimit)
        }
        d.exceptionFrames = describe(body["lastExceptionBacktrace"] as? [[String: Any]] ?? [], limit: exceptionFrameLimit)
        return d
    }

    /// The report that belongs to a run: the one with the run's process id, else
    /// the newest written after the run began and before this launch. Newest
    /// first by when it was captured. `nil` when there is none.
    static func pick(_ files: [(name: String, text: String)], run: RunMarker, before: Date) -> CrashDigest? {
        let digests = files.compactMap { parse($0.text) }
        let slack: TimeInterval = 5
        if let own = digests.filter({ $0.pid == Int(run.pid) && $0.pid != nil && ($0.capturedAt ?? run.launchedAt) >= run.launchedAt - slack })
            .max(by: { ($0.capturedAt ?? .distantPast) < ($1.capturedAt ?? .distantPast) }) { return own }
        return digests
            .filter { d in
                guard let at = d.capturedAt else { return false }
                return at >= run.launchedAt - slack && at <= before
            }
            .max(by: { ($0.capturedAt ?? .distantPast) < ($1.capturedAt ?? .distantPast) })
    }
}
