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
}

enum RecordingPanelRules {

    /// The one line under the switch (R14.4).
    static let sendCaption = "Everyone in the meeting sees this picture instead of yours."

    /// R19.1: the choice, in Settings and in the panel.
    static let separateCaption = "Everyone gets your camera and your screen as a normal Zoom screen share. Your recording is unchanged."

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

    /// How many shot buttons sit in a row at this width: all six in the floating panel, three in
    /// the side panel, two when squeezed. Always a divisor of six, so the last row is full.
    static func shotColumns(width: CGFloat) -> Int {
        if width >= 400 { return 6 }
        if width >= 270 { return 3 }
        return 2
    }

    // MARK: The shot buttons

    /// One example of each shot, in key order 1 to 6 (R14.3). Only their labels and keys are used.
    static let buttons: [Shot] = [
        .activeSpeaker,
        .onePerson(0),
        .shareAndCamera(personID: nil, corner: DirectorRules.defaultCorner, widthFraction: DirectorRules.defaultWidthFraction),
        .sideBySide(0, 0),
        .everyone,
        .myStage,
    ]

    /// The SF Symbol on each button.
    static func symbol(for shot: Shot) -> String {
        switch shot {
        case .activeSpeaker: return "waveform"
        case .onePerson: return "person.fill"
        case .shareAndCamera: return "rectangle.inset.bottomtrailing.filled"
        case .sideBySide: return "rectangle.split.2x1.fill"
        case .everyone: return "square.grid.2x2.fill"
        case .myStage: return "rectangle.on.rectangle"
        }
    }

    /// A shot with a person to choose needs someone to choose: One person needs one other
    /// person, Side by side two. The rest can always be picked (Share + camera with nobody
    /// shows the share alone).
    static func isAvailable(key: Int, people: [PanelPerson]) -> Bool {
        switch key {
        case 2: return people.count >= 1
        case 4: return people.count >= 2
        case 1, 3, 5, 6: return true
        default: return false
        }
    }

    /// Why a button is grey, for its tooltip.
    static func unavailableReason(key: Int) -> String? {
        switch key {
        case 2: return "Needs someone else in the meeting."
        case 4: return "Needs two other people in the meeting."
        default: return nil
        }
    }

    // MARK: The choices row (R14.2)

    struct ChoiceRow: Equatable {
        var firstPerson = false
        var secondPerson = false
        var corner = false
        var isEmpty: Bool { !firstPerson && !secondPerson && !corner }
    }

    /// Which pickers the selected shot shows. Nothing for the rest, and the row folds away.
    static func choiceRow(for shot: Shot) -> ChoiceRow {
        switch shot {
        case .onePerson: return ChoiceRow(firstPerson: true)
        case .shareAndCamera: return ChoiceRow(firstPerson: true, corner: true)
        case .sideBySide: return ChoiceRow(firstPerson: true, secondPerson: true)
        case .activeSpeaker, .everyone, .myStage: return ChoiceRow()
        }
    }

    /// What the live shot already says, laid over the panel's choices, so a picker shows
    /// what is on air.
    static func choices(_ base: ShotChoices, showing shot: Shot) -> ShotChoices {
        var out = base
        switch shot {
        case .onePerson(let a): out.person = a
        case .shareAndCamera(let id, let corner, let fraction):
            out.person = id
            out.corner = corner
            out.widthFraction = fraction
        case .sideBySide(let a, let b):
            out.person = a
            out.second = b
        case .activeSpeaker, .everyone, .myStage: break
        }
        return out
    }

    /// Keeps the choices pointing at people who are still there; fills a missing first person
    /// (and a second, different one) from the roster.
    static func settled(_ choices: ShotChoices, people: [PanelPerson]) -> ShotChoices {
        var out = choices
        let ids = people.map(\.id)
        if let p = out.person, !ids.contains(p) { out.person = nil }
        if let s = out.second, !ids.contains(s) || s == out.person { out.second = nil }
        if out.person == nil { out.person = ids.first }
        if out.second == nil { out.second = ids.first { $0 != out.person } }
        return out
    }

    /// The shot a button or a key picks, with the choices it used. Nil when the key is not
    /// 1 to 6 or the people are not there for it.
    static func pick(key: Int, choices: ShotChoices, people: [PanelPerson]) -> (shot: Shot, choices: ShotChoices)? {
        guard isAvailable(key: key, people: people) else { return nil }
        let filled = settled(choices, people: people)
        // Share + camera starts on the share alone until a person is picked; the others fill in.
        var used = filled
        if key == 3 { used.person = choices.person.flatMap { id in people.contains { $0.id == id } ? id : nil } }
        guard let shot = Shot.forKey(key, choices: used) else { return nil }
        return (shot, used)
    }

    /// A choice changed while its shot is live: the live shot, rebuilt. Nil when the live shot
    /// has no choices (nothing to change on air).
    static func rebuilt(live shot: Shot, choices: ShotChoices) -> Shot? {
        guard !choiceRow(for: shot).isEmpty else { return nil }
        return Shot.forKey(shot.key, choices: choices)
    }

    static func cornerName(_ corner: Corner) -> String {
        switch corner {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }

    // MARK: Keys (R14.3)

    /// The shot key a key press means: a bare 1 to 6. Anything with Command, Control or Option
    /// held belongs to someone else.
    static func shotKey(characters: String?, holdsChordModifier: Bool) -> Int? {
        guard !holdsChordModifier, let c = characters, c.count == 1, let n = Int(c), (1...6).contains(n) else { return nil }
        return n
    }

    // MARK: Words

    /// The tag over the preview, from the take the coordinator already publishes.
    static func tag(recording: Bool, paused: Bool, saving: Bool) -> (text: String, live: Bool) {
        if saving { return ("Saving", false) }
        if recording { return paused ? ("Paused", false) : ("REC", true) }
        return ("Not recording", false)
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
