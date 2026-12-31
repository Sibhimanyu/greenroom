//
//  ZoomRoomAdapter.swift
//  Greenroom
//
//  The Zoom half of the Room (studio-recording R123): the meeting roster and the share viewer, read as plain values
//  (`RoomSource`). No Zoom type leaves this file. The pure `RoomRules.make` turns them into the one `Room`.
//
import Foundation

struct ZoomRoomAdapter: RoomSource {
    let client: ZoomMeetingSDKClient

    /// R28.3: ask Zoom who shares, not only wait for its event (a share whose event never came is still found).
    func reconcileShare() { MainActor.assumeIsolated { client.shareViewer.reconcile() } }

    func roomMembers() -> [RoomMember] {
        MainActor.assumeIsolated {
            client.meetingRoster().map { RoomMember(id: $0.id, name: $0.name, videoOn: $0.videoOn, isMyself: $0.isMyself,
                                                  muted: $0.isMuted || !$0.hasJoinedAudio) }
        }
    }

    func remoteShare() -> RoomRemoteShare? {
        MainActor.assumeIsolated { client.shareViewer.current.map { RoomRemoteShare(userID: $0.userID, sourceID: $0.sourceID) } }
    }
}
