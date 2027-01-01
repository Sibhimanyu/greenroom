//
//  PersonRow.swift
//  Greenroom Rooms
//
//  One person in the panel, the audience's one line, and the groups' names. What can be done to a person is in
//  the row's menu (its More button, secondary click, or VoiceOver's actions).
//

import SwiftUI

struct PanelGroup: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
            .padding(.top, 12).padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct PanelNameLines: View {
    let name: String
    let detail: String
    /// Something pressed for them is still going; `problem`: the last press did not work.
    var wait: RoomWaitSign? = nil
    var problem: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.rooms(.body, .semibold)).lineLimit(1)
            if let wait, wait.spinner {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(wait.words).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted).lineLimit(1)
                }
            } else if let problem {
                RoomDoorProblem(problem)
            } else {
                Text(detail).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PersonRow: View {
    let person: RoomPerson
    let actions: RoomActions
    /// A press on the row opens their card; not while the list is shown to everyone.
    var opensCard = true
    /// Their emoji, when it is the row\u{2019}s to show.
    var emoji: String? = nil

    var body: some View {
        if person.isYou {
            // Room for the More button the others have, so the mics and cameras line up.
            row.padding(.trailing, 30 + RoomsSpace.x1)
        } else {
            HStack(spacing: RoomsSpace.x1) {
                pressable
                    .roomsContextMenu(name: "More for \(person.name)", rows: menuRows)
                // The same menu, to be seen: a right click is not found by looking.
                if !(person.menu ?? []).isEmpty {
                    RoomsMenuButton(name: "More for \(person.name)", rows: menuRows) {
                        RoomsIcon(RoomsSymbol.more).frame(width: 30, height: 36).contentShape(Rectangle())
                    }
                    .accessibilityLabel("More for \(person.name)")
                }
            }
        }
    }

    @ViewBuilder private var pressable: some View {
        if opensCard {
            row.onTapGesture { actions.openPerson(person.id) }
                .accessibilityAction { actions.openPerson(person.id) }
                .accessibilityAddTraits(.isButton)
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                PersonSquare(person).accessibilityHidden(true)
                PanelNameLines(name: person.name, detail: person.place, wait: person.waits.first, problem: person.problem)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            HStack(spacing: RoomsSpace.x2) {
                // Their emoji only when no tile of theirs is on a screen here.
                if let emoji { Text(emoji).font(.rooms(.heading)).accessibilityHidden(true) }
                if person.hand != nil { RoomsIcon("hand.raised.fill").foregroundStyle(Brand.ink) }
                // A presenter: that they share, and their computer's sound.
                if person.tier == .team && person.isSharing { RoomsIcon(RoomsSymbol.share).foregroundStyle(Brand.ink) }
                if let sound = person.sound { device(!sound.muted, on: RoomsSymbol.speaker, off: RoomsSymbol.speakerOff) }
                if person.hasMic { device(person.micOn, on: RoomsSymbol.mic, off: RoomsSymbol.micOff) }
                if person.hasCamera { device(person.cameraOn, on: RoomsSymbol.camera, off: RoomsSymbol.cameraOff) }
            }
            // The press shows at once; the spinner and words follow only if it is still going.
            .opacity(person.waits.isEmpty ? 1 : 0.4)
        }
        // Why a press did not work takes two lines: kept off the rows above and below.
        .padding(.vertical, person.problem == nil ? 0 : RoomsSpace.x2)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private var phoneMic: RoomPersonMenu? { person.menu?.first { $0 == .turnMicOn || $0 == .turnMicOff } }

    /// Off is struck through, and red only for your own.
    private func device(_ isOn: Bool, on: String, off: String) -> some View {
        RoomsIcon(isOn ? on : off)
            .foregroundStyle(!isOn && person.isYou ? Brand.red : (isOn ? Brand.ink : Brand.muted))
    }

    private var spoken: String {
        var words = [person.name, person.place] + person.waits.map(\.spoken) + [person.problem].compactMap { $0 }
        if person.hand != nil { words.append("hand raised") }
        if let emoji { words.append("reacted \(emoji)") }
        if person.tier == .team && person.isSharing { words.append("sharing") }
        if let sound = person.sound { words.append("computer sound \(sound.muted ? "muted" : "on")") }
        if person.hasMic { words.append("mic \(person.micOn ? "on" : "off")") }
        if person.hasCamera { words.append("camera \(person.cameraOn ? "on" : "off")") }
        return words.joined(separator: ", ")
    }

    private func menuRows() -> [RoomsMenuRow] { person.menuRows(actions) }
}

extension RoomPerson {
    /// What can be done with them: the same rows from their line and from their face.
    func menuRows(_ actions: RoomActions) -> [RoomsMenuRow] {
        (menu ?? []).map { entry in
            let going = wait(for: entry)
            return RoomsMenuRow(title: cardTitle(entry), unavailable: going?.words ?? unavailable(entry)) {
                actions.personMenu(id, entry)
            }
        }
    }
}

/// The audience is one line with a count.
struct AudienceRow: View {
    let count: Int
    var body: some View {
        HStack(spacing: 10) {
            PersonSquare(count: count).accessibilityHidden(true)
            PanelNameLines(name: "\(count) watching", detail: "They can ask and react")
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}
