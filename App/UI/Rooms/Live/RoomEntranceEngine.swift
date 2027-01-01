//
//  RoomEntranceEngine.swift
//  Greenroom Rooms
//
//  What the door (`RoomEntrance`) needs of the engine. Foundation only.
//

import Foundation

/// The one link's answer to a press on its door. `needsCall`: someone who can only come by the call was let in.
enum RoomKnockAnswer { case notOurs, done, needsCall }

/// What the door needs of the engine and of the services behind it (`CoordinatorController+RoomEngine.swift`).
@MainActor protocol RoomEntranceEngine: AnyObject {
    var roomFacts: RoomEngineFacts { get }
    func recordTake()
    // Guests.
    var roomIsAddingCall: Bool { get }
    var attachStillWanted: Bool { get }
    var roomTakeUnderWay: Bool { get }
    var oneLinkIsInUse: Bool { get }
    var oneLinkGaveUp: Bool { get }
    var roomPlainGuestWords: [String] { get }
    func addCallToRoom(done: @escaping (String?) -> Void)
    func oneLinkCallFailed()
    /// The room is still opening and will start a call: what that needs is read now. Asked on every beat.
    func prepareRoomCall()
    func forgetRoomCallPrep()
    // What was waiting for the room or the sign-in.
    var roomSignedIn: Bool { get }
    var roomLaptopAsked: Bool { get }
    /// The service behind the presenter\u{2019}s code is running with a session wanted.
    var roomLaptopServed: Bool { get }
    var roomAudienceHadCode: Bool { get }
    var roomQuestionsTakeAnytime: Bool? { get }
    func askForRoomLaptop()
    func openRoomQuestionsIfWanted(rolling: Bool)
    // The door and the people.
    func answerDirectKnock(_ knock: String, allow: Bool) -> RoomKnockAnswer
    func admitToCall(_ id: UInt32) -> Bool
    /// False when the call refused; so too `muteInCall` and `removeFromCall`.
    func turnAwayFromCall(_ id: UInt32) -> Bool
    func muteInCall(_ id: UInt32) -> Bool
    func lowerHandInCall(_ id: UInt32) -> Bool
    /// Ask to unmute, turn off the camera, ask to turn it on; false when the call refused.
    func askInCall(_ id: UInt32, _ entry: RoomPersonMenu) -> Bool
    /// Every one of the call\u{2019}s people but you; false when the call refused.
    func muteEveryoneInCall() -> Bool
    /// Nobody new may join, or may again; false when the call refused.
    func lockCall(_ locked: Bool) -> Bool
    func chooseRoomOnlyYouShare(_ on: Bool)
    func removeFromCall(_ id: UInt32) -> Bool
    /// `refused` hears when a presenter could not be let in: at once when all four places are taken (true), else later.
    func answerRoomLaptop(_ key: String, allow: Bool, refused: @escaping (_ full: Bool) -> Void)
    func admitRoomCrew(_ key: String, allow: Bool)
    func setRoomCrew(_ id: String, operator: Bool)
    func removeRoomCrew(_ id: String)
    /// The room’s helper code and its door; nil before the room has one to ask.
    var roomHelperCode: RoomHelperCodeLink? { get }
    func actOnOneLink(_ person: String, _ entry: RoomPersonMenu) -> Bool
    func oneLinkID(_ key: String) -> UInt32?
    func toggleRoomCamera(_ uid: String) -> String?
    func setRoomPhoneMic(_ uid: String, on: Bool)
    func removeWifiDevice(uid: String)
}

extension RoomEntranceEngine {
    func prepareRoomCall() {}
    func forgetRoomCallPrep() {}
}
