//
//  RoomLiveSources.swift
//  Greenroom Rooms
//
//  Where the live page gets its words and a model\u{2019}s commands: two small shapes, so a test scripts them and another
//  engine can stand in. No views, no sound.
//

import Foundation

enum RoomHearingAvailability: Equatable {
    /// It cannot hear here: no microphone button.
    case none
    /// The words\u{2019} model is one download away.
    case download
    case downloading(Double)
    case ready
}

enum RoomHearingEvent: Equatable {
    /// Words still being heard: they may change.
    case partial(String)
    /// Settled.
    case final(String)
    /// How loud, 0 to 1.
    case level(Double)
    case failed(String)
}

@MainActor protocol RoomHearingSource: AnyObject {
    func availability() async -> RoomHearingAvailability
    func download(progress: @escaping (RoomHearingAvailability) -> Void) async
    /// Opens the microphone. Nil: not allowed, or there is none.
    func start() async -> AsyncStream<RoomHearingEvent>?
    func stop()
    /// Why `start` gave nothing: true where the Mac refused it, false where there is no microphone that works.
    var refused: Bool { get }
}

extension RoomHearingSource {
    var refused: Bool { false }
}

protocol RoomCommandModel: Sendable {
    /// The commands for one finished clause, one line each, as they come.
    func lines(for clause: String, room: String) -> AsyncStream<String>
}
