//
//  RoomLiveAppleModel.swift
//  Greenroom Rooms
//
//  Apple’s on-device model reading one finished clause as command lines, behind `RoomCommandModel`. Nothing leaves
//  the Mac. The words read first and the page never waits for it; plans/rooms/reports/d27-live-describe.md has the counts.
//

import Foundation
import FoundationModels

@available(macOS 26.0, *)
struct RoomLiveAppleModel: RoomCommandModel {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var instructions: String {
        """
        A person describes a room in a presenting app, one clause at a time. Answer with command lines only, one per \
        line, each exactly in one of these forms. Only what this clause asks for; nothing when it asks for nothing.
        \(RoomSpokenCommand.toolDescription)
        """
    }

    func lines(for clause: String, room: String) -> AsyncStream<String> {
        AsyncStream { out in
            let task = Task {
                let session = LanguageModelSession(instructions: Self.instructions)
                let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 120)
                let prompt = "On the page now:\n\(room.isEmpty ? "nothing" : room)\nClause: \(clause)"
                var sent = 0
                var all: [String] = []
                do {
                    for try await part in session.streamResponse(to: prompt, options: options) {
                        all = part.content.components(separatedBy: "\n")
                        // The last line may still be growing.
                        while sent < all.count - 1 { out.yield(all[sent]); sent += 1 }
                    }
                } catch {
                    out.finish()
                    return
                }
                for line in all.dropFirst(sent) where !line.isEmpty { out.yield(line) }
                out.finish()
            }
            out.onTermination = { _ in task.cancel() }
        }
    }
}
