//
//  RecordingPanelRules.swift
//  Greenroom
//
//  The pure decisions behind the recording panel (docs/specs/studio-recording.md,
//  R14): which choices a shot shows, which shots can be picked with the people
//  there are, what a number key means, the tag over the preview and the line
//  under Active speaker. Foundation only (with DirectorRules); the tests compile
//  this file as it is.
//

import CoreGraphics
import Foundation

struct PanelPerson: Equatable, Identifiable {
    let id: UInt32
    let name: String
    /// Their camera is on (a tile for someone with it off shows their name card, R13.2).
    var cameraOn = true
}

enum RecordingPanelRules {

    /// The one line under the switch (R14.4).
    static let sendCaption = "Everyone in the meeting sees this picture instead of yours."

    /// R19.1: the choice, in Settings and in the panel.
    static let separateCaption = "Everyone gets your camera and your screen as a normal Zoom screen share. Your recording is unchanged."

    /// R21: under the overlay choices.
    static let approveCaption = "New chat waits in the Chat strip until you press Show. Off: it shows as it arrives."
    static let filterCaption = "Messages with an offensive word or one of yours are held back, never shown unless you choose."
    static let overlayCaption = "Only messages to everyone appear, never private ones. The meeting sees them too when you send it this picture."

    // MARK: Where it lives (R14.6)

    enum Host: Equatable { case sidePanel, floating }

    /// The Meeting window carries the panel as a side panel; the Bar, as the floating panel.
    static func host(surfaceIsWindow: Bool) -> Host { surfaceIsWindow ? .sidePanel : .floating }

    /// What to do to the two hosts, as one value, so no caller can leave both open.
    struct Opening: Equatable {
        var openSide = false
        var closeSide = false
        var openFloating = false
        var closeFloating = false
        var isNothing: Bool { self == Opening() }
    }

    /// The shortcut: open the host the live surface uses, or close it when it is open.
    /// A stray open copy on the other host is closed in the same step.
    static func toggle(surfaceIsWindow: Bool, sideOpen: Bool, floatingOpen: Bool) -> Opening {
        var out = Opening()
        switch host(surfaceIsWindow: surfaceIsWindow) {
        case .sidePanel:
            if sideOpen { out.closeSide = true } else { out.openSide = true }
            out.closeFloating = floatingOpen
        case .floating:
            if floatingOpen { out.closeFloating = true } else { out.openFloating = true }
            out.closeSide = sideOpen
        }
        return out
    }

    /// The surface changed while the panel was open: it moves to the other host, so the
    /// shot and choices (which live in the coordinator) carry over. A closed panel stays closed.
    static func surfaceChanged(surfaceIsWindow: Bool, sideOpen: Bool, floatingOpen: Bool) -> Opening {
        var out = Opening()
        switch host(surfaceIsWindow: surfaceIsWindow) {
        case .sidePanel:
            if floatingOpen { out.closeFloating = true; out.openSide = !sideOpen }
        case .floating:
            if sideOpen { out.closeSide = true; out.openFloating = !floatingOpen }
        }
        return out
    }

    /// The corner of Share + camera as it is on air, so the tiles use the last one (R20.3).
    static func choices(_ base: ShotChoices, showing shot: Shot) -> ShotChoices {
        var out = base
        if case .shareAndCamera(_, let corner, let fraction) = shot {
            out.corner = corner
            out.widthFraction = fraction
        }
        return out
    }

    /// The live Share + camera with a new corner (R20.3); nil when the live shot is not one.
    static func cornered(live shot: Shot, corner: Corner) -> Shot? {
        guard case .shareAndCamera(let id, _, let fraction) = shot else { return nil }
        return .shareAndCamera(personID: id, corner: corner, widthFraction: fraction)
    }

    static func cornerName(_ corner: Corner) -> String {
        switch corner {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }

    // MARK: Keys (R20.2)

    /// The shot key a key press means: a bare 1 to 9. Anything with Command, Control or Option
    /// held belongs to someone else.
    static func shotKey(characters: String?, holdsChordModifier: Bool) -> Int? {
        guard !holdsChordModifier, let c = characters, c.count == 1, let n = Int(c), (1...ShotTileRules.keyCount).contains(n) else { return nil }
        return n
    }

    // MARK: Words

    /// R20.1: the tag over the program: REC (red border) during a take, LIVE otherwise.
    /// The tag over the preview, from the take the coordinator already publishes.
    static func tag(recording: Bool, paused: Bool, saving: Bool) -> (text: String, live: Bool) {
        if saving { return ("Saving", false) }
        if recording { return paused ? ("Paused", false) : ("REC", true) }
        return ("LIVE", false)
    }

    /// Under Active speaker: who is on screen for it. Nil before anyone has spoken.
    static func speakerCaption(speaker: UInt32?, ownerName: String, people: [PanelPerson]) -> String? {
        guard let speaker else { return nil }
        if speaker == SpeakerDwell.owner { return ownerName }
        return people.first { $0.id == speaker }?.name
    }

    /// What stands in for the picture when there is none (no program until the meeting's picture exists).
    static let noPreview = "The preview starts with the meeting."
}
