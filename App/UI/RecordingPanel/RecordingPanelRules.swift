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

enum RecordingPanelRules {

    // Why a faded button is faded (`.unavailable(because:)`): the words beside each guard.
    static let lineUpFirstReason = "Line a scene up first."
    static let noEarlierSceneReason = "There is no earlier scene to go back to."
    static let askedRecentlyReason = "You asked a moment ago. Try again in a minute."

    /// R21: under the overlay choices.
    /// R29.4: the meeting never sees the program, so the caption no longer says it might.
    static let overlayCaption = "Only messages to everyone appear, never private ones. They are on the recording only. A Chat or Reactions box in a scene always shows."
    /// R143: the switch is the livestream look, not the Chat box.
    static let liveCommentsHelp = "Messages pop up over the picture, bottom left, then fade, like a livestream. A Chat box in a scene shows either way."

    /// R133: why a chip is on and cannot be turned off here: its switch is off, but the scene on air has the box.
    static func boxKeepsOn(_ title: String, switchOn: Bool, shown: Bool) -> String? {
        shown && !switchOn ? "This scene has a \(title) box, so it always shows." : nil
    }

    // MARK: In Everyone (R141)

    struct EveryoneRow: Equatable, Identifiable {
        let id: UInt32
        let name: String
        let hidden: Bool
    }

    /// The section shows in a meeting with someone else in it, while the scene on air or lined up has an Everyone box.
    static func showsEveryone(mode: SessionMode, people: [PanelPerson], onAir: ShotDesign, next: ShotDesign?) -> Bool {
        mode == .meeting && !people.isEmpty
            && [onAir, next].contains { $0?.boxes.contains { $0.role == .everyoneGrid } == true }
    }

    /// One row for each other person with a camera on, and for anyone hidden, in the roster's order.
    static func everyoneRows(people: [PanelPerson], hidden: Set<UInt32>) -> [EveryoneRow] {
        people.filter { $0.cameraOn || hidden.contains($0.id) }.map { EveryoneRow(id: $0.id, name: $0.name, hidden: hidden.contains($0.id)) }
    }

    /// What the folded section says; nil with nobody hidden.
    static func hiddenNote(_ rows: [EveryoneRow]) -> String? {
        let n = rows.filter(\.hidden).count
        return n == 0 ? nil : "\(n) hidden"
    }

    /// The line in place of the box's people when there is nothing to show; nil otherwise.
    static func everyoneNote(_ rows: [EveryoneRow]) -> String? {
        if rows.isEmpty { return "Nobody else has a camera on." }
        return rows.allSatisfy(\.hidden) ? "Everyone is hidden from the Everyone box." : nil
    }

    static let hideHelp = "Hide from the Everyone box", showHelp = "Show in the Everyone box"

    static func everyoneSpoken(_ row: EveryoneRow) -> String {
        row.hidden ? "Show \(row.name) in the Everyone box" : "Hide \(row.name) from the Everyone box"
    }

    // MARK: Size (R30.17)

    /// The floating panel is never taller than the screen's visible height less a margin each side; taller content
    /// scrolls. A floor keeps it usable on a very small screen.
    static func floatingHeight(needed: CGFloat, visibleHeight: CGFloat, margin: CGFloat = 24, floor: CGFloat = 240) -> CGFloat {
        min(needed, max(floor, visibleHeight - 2 * margin))
    }



    /// A workspace places the panel at its rectangle's full size (layouts-builder R51.4): the rectangle's width
    /// and height, never smaller than the panel's minimum 360 x 400 and never bigger than the screen's visible
    /// area. The top left stays where the rectangle's is (the caller's).
    static let minimumSize = CGSize(width: 360, height: 400)
    static func placedSize(rect: CGSize, visible: CGSize) -> CGSize {
        CGSize(width: min(max(rect.width, minimumSize.width), max(minimumSize.width, visible.width)),
               height: min(max(rect.height, minimumSize.height), max(minimumSize.height, visible.height)))
    }

    /// R35.13: the Meeting window's Studio column (the other panels keep `MeetingWindowLayout.sidePanelWidth`).
    static let sideColumnWidth: CGFloat = 400
    /// R35.13: the Bar's floating panel is this tall unless the screen is not (R30.17).
    static let floatingPanelHeight: CGFloat = 780

    // MARK: Where it lives (R14.6)

    enum Host: Equatable { case sidePanel, floating }

    /// The Meeting window carries the panel as a side panel; the Bar, as the floating panel. R135: a workspace that gives
    /// the panel a place of its own keeps it a window there, whatever the surface.
    static func host(surfaceIsWindow: Bool, workspacePlaces: Bool = false) -> Host {
        surfaceIsWindow && !workspacePlaces ? .sidePanel : .floating
    }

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
    static func toggle(surfaceIsWindow: Bool, workspacePlaces: Bool = false, sideOpen: Bool, floatingOpen: Bool) -> Opening {
        var out = Opening()
        switch host(surfaceIsWindow: surfaceIsWindow, workspacePlaces: workspacePlaces) {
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
    static func surfaceChanged(surfaceIsWindow: Bool, workspacePlaces: Bool = false, sideOpen: Bool, floatingOpen: Bool) -> Opening {
        var out = Opening()
        switch host(surfaceIsWindow: surfaceIsWindow, workspacePlaces: workspacePlaces) {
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
        if let place = shot.cornerCamera {
            out.corner = place.corner
            out.widthFraction = place.widthFraction
        }
        return out
    }

    /// The live Share + camera with a new corner (R20.3); nil when the live shot is not one.
    static func cornered(live shot: Shot, corner: Corner) -> Shot? {
        guard let place = shot.cornerCamera else { return nil }
        return shot.movingCorner(to: corner, widthFraction: place.widthFraction)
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

    /// What a key press does in the panel (R35.2): the same set in the side panel, the popped-out window and the
    /// floating panel. Supersedes R20.3 (a number cuts) and R22.2 (Return and Delete moderated chat; moderation is
    /// gone): the keys belong to the switcher.
    enum PanelKey: Equatable {
        /// 1 to 9: line the shot up in Next.
        case queue(Int)
        /// Shift + 1 to 9: cut straight to it.
        case hotCut(Int)
        /// Return: cut Next onto the recording.
        case cut
        /// F: fade Next onto the recording (0.5 s).
        case fade
        /// B or Delete: back to the shot before.
        case back
        /// A: Auto on or off.
        case toggleAuto
        /// S: line up the person who shares; pressed again it cuts.
        case queueSharer
        /// ?: the key map.
        case keyMap
    }

    /// The digit keys' key codes (the ANSI row and the keypad), for Shift + number, where the characters
    /// are the shifted symbols.
    private static let digitKeyCodes: [UInt16: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
        83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9,
    ]

    static func panelKey(characters: String?, keyCode: UInt16, holdsChordModifier: Bool, shift: Bool = false) -> PanelKey? {
        guard !holdsChordModifier else { return nil }
        if shift, let n = digitKeyCodes[keyCode] { return .hotCut(n) }
        if let n = shotKey(characters: characters, holdsChordModifier: false) { return .queue(n) }
        switch keyCode {
        case 36, 76: return .cut
        case 51, 117: return .back
        default: break
        }
        guard let c = characters?.lowercased(), c.count == 1 else { return nil }
        switch c {
        case "f": return .fade
        case "b": return .back
        case "a": return .toggleAuto
        case "s": return .queueSharer
        case "?": return .keyMap
        case "/": return shift ? .keyMap : nil
        default: return nil
        }
    }

    /// The key map overlay's rows (R35.2), the same words the buttons use.
    static let keyMap: [(keys: String, does: String)] = [
        ("1 \u{2013} 9", "Line a scene up in Next"),
        ("\u{21E7} 1 \u{2013} 9", "Cut straight to a scene"),
        ("\u{21A9}", "Cut Next onto the recording"),
        ("F", "Fade Next onto the recording"),
        ("B  or  \u{232B}", "Back to the scene before"),
        ("S", "Line up whoever is sharing; again to cut"),
        ("A", "Auto on or off"),
        ("?", "This key map"),
    ]

    /// R30.3: the side panel in the Meeting window takes the same keys as the floating panel, but only while it is
    /// open, the Meeting window is the key window, and no text field has focus (typing in Chat or a filter field is
    /// never a shot key).
    static func sidePanelTakesKeys(sideOpen: Bool, meetingWindowIsKey: Bool, textFieldFocused: Bool) -> Bool {
        sideOpen && meetingWindowIsKey && !textFieldFocused
    }

    // MARK: Words

    /// R20.1, R30.18: the tag over the program: REC (red border) only while a take records, Preview otherwise (nothing
    /// is being recorded, so nothing says LIVE and nothing is red).
    /// The tag over the preview, from the take the coordinator already publishes.
    static func tag(recording: Bool, paused: Bool, saving: Bool) -> (text: String, live: Bool) {
        if saving { return ("Saving", false) }
        if recording { return paused ? ("Paused", false) : ("REC", true) }
        return ("Preview", false)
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
