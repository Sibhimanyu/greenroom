//
//  RoomWebPress.swift
//  Greenroom Rooms
//
//  A web press in an open room that would otherwise change the person's own saved settings: it goes the way of the
//  room's own menus, so the choice is the room's. Every other command goes on as it did.
//

import Foundation

@MainActor protocol RoomWebPressEngine: AnyObject {
    var webCameraIsOff: Bool { get }
    var webMainCamera: String { get }
    func webSetCamera(on: Bool)
    func webChooseCamera(_ uid: String)
    func webChooseMic(_ uid: String)
}

enum RoomWebPress {
    static let onTheMac = "Change this on your Mac."

    enum Outcome: Equatable {
        /// Not one of these: run it as usual.
        case notMine
        case done
        case refused(String)
    }

    @MainActor static func perform(_ command: CoHostRules.Command, on engine: RoomWebPressEngine) -> Outcome {
        switch command {
        case .pickMic(let uid):
            engine.webChooseMic(uid)
        case .setCamera(let uid, let on):
            camera(uid, on: on, engine)
        case .toggleCamera(let uid):
            camera(uid, on: engine.webCameraIsOff || engine.webMainCamera != uid, engine)
        // Saved settings with no room choice of their own.
        case .setMacSound, .setProjector, .toggleProjector, .removeSlide:
            return .refused(onTheMac)
        default:
            return .notMine
        }
        return .done
    }

    @MainActor private static func camera(_ uid: String, on: Bool, _ engine: RoomWebPressEngine) {
        guard on else { return engine.webSetCamera(on: false) }
        if engine.webCameraIsOff { engine.webSetCamera(on: true) }
        if engine.webMainCamera != uid { engine.webChooseCamera(uid) }
    }
}
