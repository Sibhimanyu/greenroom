//
//  OwnShareStatus.swift
//  Greenroom
//
//  R114.3 (docs/specs/studio-recording.md): the one answer to "am I sharing right now". Built from the chosen target, how
//  the screen is delivered (a Zoom share, or In my video), the share channel's state and Zoom's own report of a share
//  from this Mac. The toolbar's Share / Stop Share, the Share and Present menus, the pill, the Meeting window's card,
//  Draw, Stop sharing and "my screen is on the recording" (R111) all read it; nobody asks the chosen target, the
//  channel or Zoom's flag alone. Pure and Foundation only.
//
import Foundation

enum OwnShareStatus: Equatable {
    /// Nothing is shared and Zoom reports no share from this Mac.
    case none
    /// The chosen screen goes to the meeting as a Zoom share (the share channel).
    case share
    /// The chosen screen is in the meeting's video (In my video): there is no Zoom share, and the screen is on air.
    case inMyVideo
    /// A display shared through Zoom's own sharing ("Also share a display"): not Greenroom's target.
    case zoomDisplay
    /// A screen is chosen but Zoom ended its share.
    case endedByZoom
    /// A screen is chosen but Zoom would not start its share (the SDK layer's key: other-sharing, host-only, ...).
    case refused(String)

    /// - Parameters:
    ///   - targetSharesNothing: the chosen target is Nothing.
    ///   - delivery: `ShareDeliveryRules.effective` (Record mode is always as a share).
    ///   - channel: the share channel's state (a refusal is only news while delivery is a share).
    ///   - zoomReportsOwnShare: Zoom's report that a share from this Mac is running (`ShareViewer.selfSharing`).
    static func make(targetSharesNothing: Bool, delivery: ShareDelivery, channel: ChannelRules.ShareChannelState,
                     zoomReportsOwnShare: Bool) -> OwnShareStatus {
        if targetSharesNothing { return zoomReportsOwnShare ? .zoomDisplay : .none }
        // A refusal belongs to the Zoom share. With In my video there is none, so it cannot be refused or ended.
        if delivery == .inMyVideo { return .inMyVideo }
        if case .refused(let key) = channel {
            // A display shared through Zoom's own sharing after the chosen one ended is a share that exists.
            if zoomReportsOwnShare { return .zoomDisplay }
            return key == "ended" ? .endedByZoom : .refused(key)
        }
        return .share
    }

    /// The chosen screen reaches the meeting (as a share or in the video): Stop sharing turns the target off.
    var isGreenroomShare: Bool { self == .share || self == .inMyVideo }

    /// The meeting has a share from this Mac, however it was started: the toolbar says Stop Share, Draw is offered.
    var meetingHasMyShare: Bool { isGreenroomShare || self == .zoomDisplay }

    /// A screen is chosen, whether or not the meeting gets it: the recording has it (R111).
    var screenIsChosen: Bool {
        switch self {
        case .share, .inMyVideo, .endedByZoom, .refused: return true
        case .none, .zoomDisplay: return false
        }
    }

    /// Chosen, but Zoom ended or refused it: the menus say "Share again", no tick.
    var needsShareAgain: Bool { screenIsChosen && !isGreenroomShare }

    /// What Stop sharing does: the chosen target goes off, or (a display shared through Zoom itself) Zoom's share stops.
    enum StopAction: Equatable { case turnTargetOff, stopZoomShare, nothingToStop }

    var stopAction: StopAction {
        if isGreenroomShare { return .turnTargetOff }
        return self == .zoomDisplay ? .stopZoomShare : .nothingToStop
    }
}
