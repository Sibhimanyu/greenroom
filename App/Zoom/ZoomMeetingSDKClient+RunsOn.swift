//
//  ZoomMeetingSDKClient+RunsOn.swift
//  Greenroom Rooms
//
//  What the call\u{2019}s chat lets you send, for "Say it runs on Greenroom".
//

import ZoomSDK

extension ZoomMeetingSDKClient {
    /// Only a filled-in answer is believed: with none, the send itself is refused and `RoomRunsOn` takes that.
    func runsOnChat() -> RoomRunsOn.Can {
        guard let status = ZoomSDK.shared().getMeetingService()?.getMeetingActionController().getChatStatus()
        else { return RoomRunsOn.Can() }
        let mine: ZoomSDKNormalMeetingChatPrivilege? = status.getNormalMeetingPrivilege()
        guard let mine, mine.canChat else { return RoomRunsOn.Can() }
        return RoomRunsOn.Can(everyone: mine.canChatToAll, one: mine.canChatToIndividual)
    }
}
