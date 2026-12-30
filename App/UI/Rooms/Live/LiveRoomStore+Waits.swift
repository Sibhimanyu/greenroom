//
//  LiveRoomStore+Waits.swift
//  Greenroom Rooms
//
//  Where the waits and the stalls are written down (`RoomWaits`, `RoomStallWatch`).
//

import AppKit
import Combine

extension LiveRoomStore {
    func startWaits() {
        let waits = visit.waits
        waits.log = { CoordinatorController.sessionLog($0) }
        sharingBar.waits = waits
        let stalls = visit.stalls
        stalls.start { CoordinatorController.sessionLog($0) }
        startEnergy()
        waits.started = {
            stalls.doing($0.rawValue)
            if $0 == .share { stalls.lookClosely() }
        }
        $page.sink { stalls.doing("page \($0.rawValue)") }.store(in: &bag)
        let wake = RoomServiceWake(origin: QuestionsRules.serviceOrigin)
        wake.online = { NetworkPathWatch.shared.isOnline }
        wake.answered = { waits.say(.wake, seconds: $0) }
        visit.wakeService = { wake.wake() }
        NotificationCenter.default.publisher(for: RoomPlayer.opened)
            .sink { note in
                guard let seconds = note.userInfo?["seconds"] as? TimeInterval else { return }
                waits.say(.watch, seconds: seconds, note.userInfo?["outcome"] as? String ?? "")
            }.store(in: &bag)
    }

    /// The app\u{2019}s first page is on the screen.
    func drewFirstPage() {
        visit.waits.home(launchedAt: NSRunningApplication.current.launchDate)
        visit.wakeService()
    }
}
