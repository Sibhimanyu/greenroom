//
//  RoomLife+Owners.swift
//  Greenroom Rooms
//
//  Who holds a piece of the open room, and what each does when it has gone. Each is owned where it is made
//  (`visit.life.own`); none is ended from a list anywhere else (RoomLifeTests).
//

extension LiveRoomStore: RoomOwned {}
extension LiveRoomSharing: RoomOwned { func roomGone() { end() } }
extension LiveRoomChat: RoomOwned { func roomGone() { end() } }
extension LiveRoomPeopleWindow: RoomOwned { func roomGone() { end() } }
extension LiveRoomPanelWindows: RoomOwned { func roomGone() { end() } }
extension LiveRoomRecordingView: RoomOwned { func roomGone() { end() } }
extension LiveRoomShareKept: RoomOwned { func roomGone() { end() } }
extension LiveRoomControls: RoomOwned { func roomGone() { reset() } }
extension LiveRoomHelpers: RoomOwned { func roomGone() { follow(pageIsUp: false) } }
extension LiveRoomAudience: RoomOwned { func roomGone() { roomClosed() } }
extension RoomReacting: RoomOwned { func roomGone() { end() } }
extension RoomCameraAccess: RoomOwned { func roomGone() { forget() } }
extension RoomSaying: RoomOwned { func roomGone() { forget() } }
extension RoomFaceLoader: RoomOwned { func roomGone() { clear() } }
