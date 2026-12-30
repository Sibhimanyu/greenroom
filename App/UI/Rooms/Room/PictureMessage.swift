//
//  PictureMessage.swift
//  Greenroom Rooms
//
//  A message where the picture would be, and the one problem, said above it.
//

import SwiftUI

/// Opening, camera blocked, waiting for a share.
struct PictureMessage: View {
    let notice: RoomPictureNotice
    let actions: RoomActions

    var body: some View {
        RoomsPictureMessage(icon: notice.kind == .cameraBlocked ? RoomsSymbol.camera : nil,
                            title: notice.title, text: notice.text, button: notice.button,
                            buttonIsMain: notice.kind == .cameraBlocked, action: press,
                            second: notice.second, secondAction: actions.carryOnWithoutCamera)
    }

    private func press() {
        switch notice.kind {
        case .cameraBlocked:
            if notice.button == RoomCameraTrouble.tryAgain { actions.retryOpen() } else { actions.openCameraSettings() }
        case .waitingForShare: actions.showMyCamera()
        case .failed: actions.retryOpen()
        case .opening, .gettingCallReady, .cameraOff: break
        }
    }
}

/// What a helper wrote to you. It stays until OK.
struct HelperNoteLine: View {
    let note: RoomHelperNote
    let more: Int
    let ok: () -> Void

    var body: some View {
        HStack(spacing: RoomsSpace.x3) {
            RoomsIcon(RoomsSymbol.chat)
            Text(note.line).font(.rooms(.body, .medium))
                .fixedSize(horizontal: false, vertical: true)
            if let words = RoomHelperNotes.more(more) {
                Text(words).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize()
            }
            QuietButton(RoomHelperNotes.okButton, size: .small, spoken: "OK, \(note.line)", action: ok)
        }
        .roomsNote()
        .accessibilityElement(children: .contain)
    }
}

/// The most urgent thing wrong: one line, one button.
struct PictureProblem: View {
    let problem: RoomProblem
    let actions: RoomActions

    var body: some View {
        HStack(spacing: RoomsSpace.x3) {
            RoomsIcon(problem.symbol ?? problem.kind.symbol).foregroundStyle(Brand.amber)
            Text(problem.text).font(.rooms(.body, .medium))
                .fixedSize(horizontal: false, vertical: true)
            // While it is being seen to, that is said where the button was.
            if let busy = problem.unavailable {
                // The line may say it already.
                if busy != problem.text { Text(busy).font(.rooms(.small)).foregroundStyle(Brand.muted) }
            } else if problem.isMain {
                MainButton(problem.button, size: .small, action: actions.fixProblem)
            } else if !problem.button.isEmpty {
                QuietButton(problem.button, size: .small,
                            action: problem.isLoud ? actions.fixProblem : actions.dismissProblem)
            }
            if let second = problem.second {
                QuietButton(second, size: .small, action: actions.dismissProblem)
            }
        }
        .roomsNote()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Problem: \(problem.text)")
    }
}

/// The call\u{2019}s time limit is near. In the house notice\u{2019}s place; only your screen shows it.
struct RoomCallEndingNote: View {
    let ending: RoomCallEnding
    let actions: RoomActions

    var body: some View {
        HStack(spacing: RoomsSpace.x3) {
            RoomsIcon(RoomCallEnd.timeLimit.symbol).foregroundStyle(Brand.amber)
            Text(ending.text).font(.rooms(.body, .medium)).fixedSize(horizontal: false, vertical: true)
            RoomCallEndingPress(ending: ending, actions: actions)
            QuietButton(RoomCallWarning.ok, size: .small, action: actions.closeCallEnding)
        }
        .roomsNote()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ending.text)
    }
}

/// The warning\u{2019}s own press, the same in the room and on the bar.
struct RoomCallEndingPress: View {
    let ending: RoomCallEnding
    let actions: RoomActions

    var body: some View {
        if let press = ending.press {
            switch press {
            case .tell: MainButton(press.title, size: .small, action: actions.tellCallEnding)
            case .sent: Text(press.title).font(.rooms(.small)).foregroundStyle(Brand.muted)
            case .copyLink: MainButton(press.title, size: .small, action: actions.copyLink)
            }
        }
    }
}

/// Someone left: news, not a fault. The short message at the bottom with its X; `RoomTrouble` times its going.
struct LeftNotice: View {
    let problem: RoomProblem
    let actions: RoomActions

    var body: some View {
        RoomsToast(toast: RoomListToast(kind: .message, text: problem.text, stays: true),
                   press: {}, close: actions.dismissProblem)
    }
}
