//
//  RoomLiveModel+Page.swift
//  Greenroom Rooms
//
//  What the live page\u{2019}s own presses and goings do to the words: nothing shown is lost, and no microphone is left on.
//

import Foundation

extension RoomLiveModel {
    /// Before the room is made: what is shown is what is made.
    func finishWords() {
        // Stopping settles what is half heard; `submit` alone would drop it.
        if listening { stopListening() }
        submit()
    }

    /// The microphone button.
    func talk() {
        // The box is put away while listening: what is waiting in it is said first, or the voice writes over it.
        if !listening && hearing == .ready && !typed.isEmpty { submit() }
        pressMicrophone()
    }
}
