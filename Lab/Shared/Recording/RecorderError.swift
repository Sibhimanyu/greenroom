import Foundation

enum RecorderError: LocalizedError {
    case alreadyRecording
    case writerRejected(String)
    case clipBufferNotArmed
    case nothingBuffered
    case lowDisk
    case stillSaving
    case noFolder

    var errorDescription: String? {
        switch self {
        case .alreadyRecording: return "A recording is already running."
        case .writerRejected(let why): return "The video writer could not start (\(why))."
        case .clipBufferNotArmed: return "The clip buffer is not running."
        case .nothingBuffered: return "Nothing has been buffered yet."
        case .lowDisk: return "This Mac is almost out of space."
        case .stillSaving: return "The last recording is still being saved."
        case .noFolder: return "There is no session folder to record into."
        }
    }
}
