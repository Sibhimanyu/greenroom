//
//  NotchStatusModel.swift
//  Greenroom
//
//  What the island’s drawing reads and presses (NotchStatusController fills it).
//

import SwiftUI
import AppKit

@MainActor
final class NotchStatusModel: ObservableObject {
    @Published var content: IslandContent = .none
    /// Open (a pill) or folded into the notch (nothing to see).
    @Published var shown = false
    /// Bumped to rebuild the pill in its finished state, dropping any morph a
    /// stalled main thread or a system dialog froze part way.
    @Published var settle = 0
    /// A failure opened to read its whole message; folds again on a click.
    @Published var failureOpen = false
    var notch: CGRect?
    var reduceMotion = false
    var onAction: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onCancelCountdown: (() -> Void)?
    /// Cancel on a meeting start in flight (the island is its only surface).
    var onCancelStart: (() -> Void)?
    var onUpload: ((UUID) -> Void)?
    var onNotNow: ((UUID) -> Void)?
    var onPromptCancel: ((UUID) -> Void)?
    var onPromptAlso: ((UUID) -> Void)?
    var onToastTap: ((UUID) -> Void)?
    // MARK: Rooms (`RoomsIslandView`)
    var onRoomPress: ((String, IslandCardPress) -> Void)?
    /// What will be recorded, when the count down is to another picture than the room\u{2019}s.
    @Published var countdownLook: IslandCountdownLook?
    var recordedPicture: (() -> AnyView)?
    /// The last picture of the recording, for a saved clip.
    var still: ((IslandStill) -> AnyView?)?
    /// Where the black shape is, in the panel\u{2019}s own points from its top left: presses count only there.
    var shape = CGRect.zero
}
