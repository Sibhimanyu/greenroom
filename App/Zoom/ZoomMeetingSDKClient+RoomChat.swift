//
//  ZoomMeetingSDKClient+RoomChat.swift
//  Greenroom Rooms
//
//  A line the room itself posts in the call's chat (the ask link), saying whether Zoom took it. Zoom echoes it back,
//  so the chat view and the saved chat get it the ordinary way (`ZoomChatBridge`).
//
import Foundation
import ZoomSDK

extension ZoomMeetingSDKClient {

    /// To everyone, or to one person. False when there is no chat or Zoom refused it (private chat can be off).
    func sendRoomChat(_ text: String, to userID: UInt32 = 0) -> Bool {
        guard let controller = chatController() else { return false }
        let builder = ZoomSDKChatMsgInfoBuilder()
            .setContent(text)
            .setReceiver(userID)
            .setMessageType(userID == 0 ? ZoomSDKChatMessageType_To_All : ZoomSDKChatMessageType_To_Individual)
        return controller.sendChatMsg(to: builder.build()) == ZoomSDKError_Success
    }
}
