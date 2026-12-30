//
//  RoomTitleBar.swift
//  Greenroom Rooms
//
//  Back with the room's name, what is on, who is here, and Add people. Past sessions and room settings keep the Kit's bar.
//

import SwiftUI

struct RoomTitleBar: View {
    let model: RoomModel
    let actions: RoomActions
    @Environment(\.roomsPerson) private var you

    var body: some View {
        RoomsTitleBar {
            RoomNameAndCall(model: model, actions: actions)
        } center: {
            // Every word where they fit; in a narrow window the others show their icons only.
            ViewThatFits(in: .horizontal) {
                pills(words: true)
                pills(words: false)
            }
        } trailing: {
            if model.iAmSharing && !model.hides.contains(.fold) {
                TitleButton(title: "Fold", icon: RoomsSymbol.fold, spoken: "Fold into the bar", action: actions.fold)
            }
            if model.counted.count > 1 { faces.padding(.trailing, RoomsSpace.x2) }
            if model.showsControls {
                QuietButton("Add people", icon: RoomsSymbol.plus) {
                    if model.add == nil { actions.openAdd(.choose) } else { actions.closeAdd() }
                }
            }
        }
    }

    /// What is on and who waits: here, so nothing of ours is on the recorded picture.
    private func pills(words: Bool) -> some View {
        HStack(spacing: RoomsSpace.x2) {
            if let take = model.recording {
                RoomTimePill(take: take, open: model.card == .recording, actions: actions)
            }
            // The board\u{2019}s own tool row has this button.
            if model.iAmSharing && !model.boardUp {
                RoomPicturePill(model.stopShareWords, icon: RoomsSymbol.share,
                                spoken: model.screenUnseen ? model.stopShareTip : "Sharing your screen. Stop sharing",
                                words: words, action: actions.stopShare)
            }
            if let pill = model.audiencePill {
                RoomPicturePill(pill.title, icon: RoomsSymbol.audienceScreen, spoken: pill.spoken,
                                words: words, action: actions.audience.openCard)
            }
            if let waiting = model.doorWords, model.card != .knock {
                RoomPicturePill(waiting, icon: RoomsSymbol.person, spoken: "\(waiting). Answer",
                                words: words, action: actions.showDoor)
            }
            if model.showsQuestionsPill && model.card != .questions {
                RoomPicturePill(model.questionsPill, icon: RoomsSymbol.questions,
                                spoken: "\(model.questionsPill). Open questions", words: words) { actions.chooseTab(.questions) }
            }
        }
    }

    /// Who is here, the first three; pressing opens People.
    private var faces: some View {
        let shown = model.counted.prefix(3)
        let more = model.counted.count - shown.count
        return Button { actions.togglePanel(.people, in: model) } label: {
            HStack(spacing: -8) {
                ForEach(shown) { person in
                    RoomsAvatar(name: person.isYou ? you : person.name, fill: person.tint.color, face: person.face)
                        .overlay(Circle().strokeBorder(Brand.surface, lineWidth: 2))
                }
                if more > 0 {
                    Text("+\(more)").font(.rooms(.small, .bold)).frame(width: 36, height: 36)
                        .background(Brand.quiet, in: Circle())
                        .overlay(Circle().strokeBorder(Brand.surface, lineWidth: 2))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Participants here, \(model.counted.count)")
        .roomsTip(RoomPanel.people.title, key: .participants)
    }
}

/// Recording and how long; a press says what is going in.
private struct RoomTimePill: View {
    let take: RoomTake
    let open: Bool
    let actions: RoomActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let words = "\(take.paused ? "Paused" : "Recording") \(RoomsClock.mmss(take.seconds))"
        Button(action: actions.toggleRecordingCard) {
            HStack(spacing: 8) {
                Image(systemName: take.paused ? "pause.fill" : "circle.fill").font(.system(size: 9))
                    .foregroundStyle(Brand.timeDot)
                    .modifier(RoomsSeenPulse(isActive: !reduceMotion && !take.paused))
                Text(RoomsDigits.steady(words, .small, weight: 600))
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(Brand.surface).shadow(color: Brand.shadow, radius: 16, y: 10))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(words). Being recorded, \(open ? "shown" : "hidden")")
    }
}
