//
//  RoomUploadRules.swift
//  Greenroom Rooms
//
//  What the title bar says of a recording on its way to your cloud: starting, how far, waiting and why, there, or
//  stopped. Pure; `Kit/RoomsUploadChip.swift` draws it and `Live/RoomUploadFollow.swift` fills it.
//  Tests: `Tests/RoomUploadRulesTests.swift`.
//

import Foundation

struct RoomUpload: Equatable {
    enum Stage: Equatable { case starting, going(percent: Int), waiting(String?), done, stopped(String?) }

    /// The upload, for Try again and Dismiss.
    var id: String
    var name: String
    var stage: Stage
    /// Others on their way too.
    var more = 0
}

enum RoomUploadRules {
    /// How long "Uploaded" stays.
    static let doneStays: TimeInterval = 20

    /// One upload, as the app holds it.
    struct Fact: Equatable {
        enum State { case starting, queued, running, paused, failed, done }
        var id: String
        var title: String
        var state: State
        var fraction = 0.0
        var reason: String? = nil
        var finished: Date? = nil
    }

    /// The one to show: what moves, then what stopped, then what waits, then what has just arrived. A failure from
    /// before the app opened is Recordings' to say.
    static func shown(_ facts: [Fact], now: Date, opened: Date) -> RoomUpload? {
        let here = facts.filter { fact in
            switch fact.state {
            case .failed: return fact.finished.map { $0 >= opened } ?? true
            case .done: return fact.finished.map { now.timeIntervalSince($0) < doneStays } ?? false
            default: return true
            }
        }
        func rank(_ state: Fact.State) -> Int {
            switch state {
            case .running: return 0
            case .failed: return 1
            case .starting: return 2
            case .queued, .paused: return 3
            case .done: return 4
            }
        }
        guard let first = here.enumerated().min(by: { (rank($0.element.state), $0.offset) < (rank($1.element.state), $1.offset) })?.element
        else { return nil }
        let others = here.filter { $0.id != first.id && $0.state != .done && $0.state != .failed }.count
        return RoomUpload(id: first.id, name: name(first.title), stage: stage(first), more: others)
    }

    private static func stage(_ fact: Fact) -> RoomUpload.Stage {
        switch fact.state {
        case .starting: return fact.reason.map { .waiting($0) } ?? .starting
        case .queued, .paused: return .waiting(fact.reason)
        // Never 100 before it is there.
        case .running: return .going(percent: min(99, max(0, Int(fact.fraction * 100))))
        case .failed: return .stopped(fact.reason)
        case .done: return .done
        }
    }

    static func words(_ stage: RoomUpload.Stage) -> String {
        switch stage {
        case .starting: return "Starting upload"
        case .going(let percent): return "Uploading, \(percent)%"
        case .waiting: return "Waiting to upload"
        case .done: return "Uploaded"
        case .stopped: return "Upload stopped"
        }
    }

    /// Over its menu: whose upload, and why it stands still.
    static func header(_ upload: RoomUpload) -> [String] {
        var lines = [upload.name]
        switch upload.stage {
        case .waiting(let why?), .stopped(let why?): lines.append(why)
        case .done: lines.append("It is in your cloud.")
        case .starting, .going: lines.append("You can keep working.")
        default: break
        }
        if upload.more > 0 { lines.append("\(upload.more) more to upload") }
        return lines
    }

    /// Without the day and time the folder is named by.
    static func name(_ title: String) -> String {
        let short = title.replacingOccurrences(of: #" - \d{4}-\d{2}-\d{2} \d{2}-\d{2}(-\d{2})?$"#, with: "",
                                               options: .regularExpression)
        return short.isEmpty ? title : short
    }
}
