import Foundation

/// studio-recording R130: a camera or screen that gives no new picture while a take rolls is said once per outage, and the
/// line stays until the picture is back. Pure; `CoordinatorController+PictureOutage.swift` acts on it once a second.
enum PictureOutageRules {
    static let after: TimeInterval = 5
    /// A camera whose last picture is older than this is silent (the Stage's own "live" bound).
    static let freshWithin: TimeInterval = 2

    enum Notice: Equatable { case none, say, clear }

    static func notice(outageStart: TimeInterval?, now: TimeInterval, rolling: Bool, notified: Bool) -> Notice {
        if notified { return outageStart == nil || !rolling ? .clear : .none }
        guard rolling, let outageStart, now - outageStart >= after else { return .none }
        return .say
    }

    /// When the camera outage began, from the seconds since each chosen camera's last picture (nil: none yet). Nil when
    /// every camera is sending. `previous` keeps the start of an outage whose camera never sent anything.
    static func cameraOutageStart(ages: [TimeInterval?], now: TimeInterval, previous: TimeInterval?) -> TimeInterval? {
        let silent = ages.filter { $0.map { $0 >= freshWithin } ?? true }
        guard !silent.isEmpty else { return nil }
        let oldest = silent.compactMap { $0 }.max().map { now - $0 }
        return [previous, oldest].compactMap { $0 }.min() ?? now
    }
}
