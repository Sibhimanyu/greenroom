//
//  PersonCard.swift
//  Greenroom Rooms
//
//  One person: what you can do for them, in plain words. The same card however they came; what can't be done for
//  them is left out.
//

import SwiftUI

struct PersonCard: View {
    let person: RoomPerson
    let actions: RoomActions

    var body: some View {
        RoomSidePanel(title: person.name, onBack: actions.closePerson, onClose: actions.closeCard) { page }
    }

    private var page: some View {
        PanelPage {
            Text(person.place).font(.rooms(.small)).foregroundStyle(Brand.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, RoomsSpace.x3)
            VStack(spacing: RoomsSpace.x2) {
                // Someone still joining has no role to change yet.
                if showsOperator {
                    operatorRow
                        .padding(.horizontal, 14)
                        .frame(minHeight: 56)
                }
                if let sound = person.sound {
                    soundRows(sound)
                        .padding(.horizontal, 14)
                        .padding(.vertical, RoomsSpace.x2)
                }
                ForEach(Array(person.cardEntries.enumerated()), id: \.offset) { _, entry in
                    if let sign = person.wait(for: entry) {
                        // Where its button was; the other role\u{2019}s button waits with it.
                        if RoomWaitKind(entry) == sign.kind {
                            RoomBusyPill(sign, idle: person.cardTitle(entry), size: .big, fillsWidth: true)
                        }
                    } else {
                        QuietButton(person.cardTitle(entry), size: .big, fillsWidth: true) {
                            actions.personMenu(person.id, entry)
                        }
                    }
                }
                // One whose button is no longer among them.
                ForEach(Array(unplaced.enumerated()), id: \.offset) { _, sign in
                    RoomBusyPill(sign, size: .big, fillsWidth: true)
                }
                if let problem = person.problem { RoomDoorProblem(problem) }
            }
        } footer: {
            EmptyView()
        }
    }

    /// Waits the switch or a button above does not show.
    private var unplaced: [RoomWaitSign] {
        person.waits.filter { sign in
            !(sign.kind.group == .role && showsOperator) && !person.cardEntries.contains { RoomWaitKind($0) == sign.kind }
        }
    }

    private var showsOperator: Bool {
        person.helperRole != nil && !person.isAway && person.place != RoomHelperCodeRules.joining
    }

    private func soundRows(_ sound: RoomPersonSound) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            SwitchRow(title: "Computer sound", detail: sound.echo ? "Muted: it has the call in it." : "Heard in the room and the recording.",
                      isOn: !sound.muted) {
                actions.muteTheirSound(person.id, !sound.muted)
            }
            Slider(value: Binding(get: { Double(sound.volume) }, set: { actions.theirSoundVolume(person.id, Float($0)) }), in: 0...1) {
                Text("Computer sound volume")
            }
            .labelsHidden()
            .controlSize(.small)
            .tint(Brand.green)
        }
    }

    /// With both places taken there is no switch to press, only why.
    @ViewBuilder private var operatorRow: some View {
        if let sign = person.waits.first(where: { $0.kind.group == .role }) {
            RoomBusyPill(sign, idle: "Operator", size: .big, fillsWidth: true)
        } else if let why = person.runTaken {
            VStack(alignment: .leading, spacing: 2) {
                Text("Operator").font(.rooms(.body, .semibold))
                Text(why).font(.rooms(.small)).foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            SwitchRow(title: "Operator", detail: RoomHelperRules.operatorCan, isOn: person.canRun) {
                actions.personMenu(person.id, person.canRun ? .makeModerator : .makeOperator)
            }
        }
    }
}
