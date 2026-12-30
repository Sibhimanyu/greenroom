//
//  LiveRoomSignIn.swift
//  Greenroom Rooms
//
//  "Sign in" does one thing wherever it is pressed: the sign-in starts at once, on the Settings page that shows its
//  code, and when it is done the page goes back to the card it was pressed on.
//

import AppKit
import Combine
import Foundation

extension LiveRoomStore {
    var recordingsAway: [String] { shelf.awayDrives }

    func wireSignIn(_ a: inout RoomActions) {
        a.signIn = { [weak self] in self?.signInHere() }
        a.audience.openDisplaySettings = RoomSystemSettings.displays
        a.openWebApp = { if let page = RoomsSettingsDoor.webApp { NSWorkspace.shared.open(page) } }
        a.connectZoom = { [weak self] in
            // Signed out, the connections page can't finish: sign in first, on the page that shows the code.
            switch RoomPeopleRules.connect(signedIn: AccountStore.shared.isSignedIn) {
            case .signIn:
                self?.signInHere()
            case .connections:
                if let url = RoomsSettingsDoor.connectionsPage { NSWorkspace.shared.open(url) }
            }
        }
    }

    /// `then`: what to put up again, for a card that had to close.
    func signInHere(then: (() -> Void)? = nil) {
        guard !AccountStore.shared.isSignedIn else {
            then?()
            return
        }
        showSettings()
        signInWatch = AccountStore.shared.$state.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.signInWatch != nil, AccountStore.shared.isSignedIn else { return }
            self.signInWatch = nil
            // Somewhere else by now: they have moved on, so nothing moves them.
            guard self.page == .settings else { return }
            self.leaveSettings()
            then?()
        }
        AccountStore.shared.signIn()
    }
}
