//
//  LabTakeEndRules.swift
//
//  A laptop that leaves during a recording (docs/specs/lab-merge.md M8): why, what became of the take, and the one
//  sentence the window says.
//
import Foundation

enum LabDeparture: Equatable {
    case bookingOver, accessTaken, signedOut, sessionEnded, byPerson, removed

    func happened(to laptop: String) -> String {
        switch self {
        case .bookingOver: return "Your booking of \(laptop) is over"
        case .accessTaken: return "You can no longer use \(laptop)"
        case .signedOut: return "You were signed out"
        case .sessionEnded: return "The session on \(laptop) ended"
        case .byPerson: return "You ended the session on \(laptop)"
        case .removed: return "\(laptop) was removed"
        }
    }
}

struct LabTakeEnd: Equatable {
    enum Outcome: Equatable {
        /// It was the only one recorded: the recording stopped.
        case stopped
        /// Others are still being recorded.
        case partEnded
        /// It left while the recording was starting: nothing was recorded, or the others start without it.
        case nothingRecorded, notInIt
        /// Stop had already been pressed.
        case alreadyStopping
    }

    var laptop: String
    var why: LabDeparture
    var outcome: Outcome
    /// The recording is written and can be opened.
    var saved = false
    var session: LabSessionSummary? = nil

    var sentence: String {
        let lead = why.happened(to: laptop)
        switch outcome {
        case .stopped: return lead + (saved ? ", so the recording stopped and was saved." : ", so the recording stopped. It is being saved.")
        case .partEnded:
            return lead + (saved ? ", so the recording of \(laptop) ended early. It is saved with the rest."
                                 : ", so the recording of \(laptop) ended and is kept. The others are still recording.")
        case .nothingRecorded: return lead + " before the recording began, so nothing was recorded."
        case .notInIt: return lead + " before the recording began, so \(laptop) is not in it."
        case .alreadyStopping: return lead + (saved ? ". The recording was saved." : ". The recording you stopped is being saved.")
        }
    }
}
