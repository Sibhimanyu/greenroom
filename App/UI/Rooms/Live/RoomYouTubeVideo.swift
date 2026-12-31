//
//  RoomYouTubeVideo.swift
//  Greenroom Rooms
//
//  Which video of a recording may go to YouTube. An edited recording goes edited or not at all, as to a cloud link
//  (`RoomShareEditedOnly`): the file with what was removed or hidden stays on this Mac. Test-compiled.
//

import Foundation

@MainActor enum RoomYouTubeVideo {
    /// The edit changed after the video for YouTube was made.
    struct Changed: LocalizedError {
        var errorDescription: String? { "You edited it while it was uploading, so it was not sent. Upload it again." }
    }

    /// Why nothing of this recording may go.
    static func refusal(for take: URL) -> String? { RoomEditRender.refusal(for: take) }

    /// The edit as it stands, to tell whether it changed since.
    static func stamp(_ take: URL) -> String { RoomSender.stamp(take) }

    /// The video made for it, to be removed by the caller; nil when the recording\u{2019}s own file is what is watched.
    /// Throws when nothing may go: it is never answered with the original then.
    static func made(for take: URL,
                     write: (URL, URL) async throws -> Void = { try await RoomEditRender.writeCopy(of: $0, to: $1) })
        async throws -> URL? {
        if let why = refusal(for: take) { throw RoomEditRender.Held(errorDescription: why) }
        guard RoomEditRender.needsMaking(take: take) else { return nil }
        let draft = FileManager.default.temporaryDirectory.appendingPathComponent("room-youtube-\(UUID().uuidString).mp4")
        let before = stamp(take)
        do {
            try await write(take, draft)
            try Task.checkCancellation()
            guard stamp(take) == before else { throw Changed() }
        } catch {
            try? FileManager.default.removeItem(at: draft)
            throw error
        }
        return draft
    }

    /// The upload asks for its token before every piece: an edit saved meanwhile stops it there.
    nonisolated static func unchanged(_ take: URL, since stamp: String,
                                      token: @escaping () async throws -> String) -> () async throws -> String {
        {
            guard await RoomYouTubeVideo.stamp(take) == stamp else { throw await Changed() }
            return try await token()
        }
    }
}
