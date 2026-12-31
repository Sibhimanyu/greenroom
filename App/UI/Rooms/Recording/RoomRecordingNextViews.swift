//
//  RoomRecordingNextViews.swift
//  Greenroom Rooms
//
//  The Recording panel\u{2019}s heading over the picture, the picture and Next, a section\u{2019}s heading and the
//  "One person" row (day 28). Red is what is recorded, yellow what is next, deep green what is on; each is also said.
//

import SwiftUI

/// "Recording starts on", or "Being recorded now" with how long.
struct RoomNowHeading: View {
    let recording: Bool
    let paused: Bool
    var time: String? = nil
    /// Beside Next there is half the room.
    var short = false

    var body: some View {
        HStack(spacing: RoomsSpace.x2) {
            if recording {
                Circle().fill(paused ? Brand.muted : Brand.red).frame(width: 9, height: 9).accessibilityHidden(true)
            }
            Text(short ? (paused ? "Paused" : "Now")
                 : !recording ? RoomRecordingNext.startsOn : paused ? "Recording paused" : "Being recorded now")
                .font(.rooms(.body, .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let time { Text(time).font(.rooms(.small)).monospacedDigit().roomsQuietWords() }
        }
        .lineLimit(1)
    }
}

/// The top of the page, always one height, so nothing under the pointer moves (day 28): the recorded picture, and
/// with something ready that picture and Next side by side with "Switch to this" under them. In a wide window, with
/// the choices beside the picture, Next stands under it instead.
struct RoomRecordingTop<Live: View>: View {
    let next: RoomRecordingNextShown
    let paused: Bool
    var time: String? = nil
    /// Drawn where there is no live picture of what is next.
    let drawing: [RoomRecordingViewRules.Tile]
    /// Return switches; not while a name is being typed.
    var returnTakes = true
    let take: () -> Void
    @ViewBuilder let live: () -> Live

    @Environment(\.roomsNextBelow) private var below
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.roomsNextPicture) private var picture

    private var isReady: Bool { next.recording && next.ready != nil }
    private var split: Bool { isReady && !below }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            heading
            // The space of the large picture, whatever stands in it.
            Color.clear.aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
                .overlay { GeometryReader { space in area(space.size) } }
            if below && isReady { underneath }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.3), value: isReady)
    }

    @ViewBuilder private var heading: some View {
        if split {
            HStack(spacing: RoomsSpace.x3) {
                RoomNowHeading(recording: true, paused: paused, time: time, short: true).frame(maxWidth: .infinity)
                nextTitle.frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            RoomNowHeading(recording: next.recording, paused: paused, time: time)
        }
    }

    private var nextTitle: some View {
        Text(RoomRecordingNext.nextTitle).font(.rooms(.body, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
    }

    private func area(_ size: CGSize) -> some View {
        let half = max(0, (size.width - RoomsSpace.x3) / 2)
        let width = split ? half : size.width
        return ZStack(alignment: .topLeading) {
            live()
                .frame(width: width, height: width * 9 / 16)
                .roomsLayoutPicture(red: next.recording)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(next.recording ? "Being recorded" : "The recorded picture")
                // With Reduce Motion the one fades into the other and nothing travels.
                .id(reduceMotion && split)
                .transition(.opacity)
            if split {
                shown.frame(width: half, height: half * 9 / 16).offset(x: half + RoomsSpace.x3).transition(.opacity)
                button.frame(width: size.width).offset(y: half * 9 / 16 + RoomsSpace.x2).transition(.opacity)
            }
        }
    }

    /// Wide: Next in the empty space under the picture.
    private var underneath: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            nextTitle
            HStack(spacing: RoomsSpace.x3) {
                shown.frame(width: 160, height: 90)
                button.frame(width: 260)
            }
        }
        .transition(.opacity)
    }

    private var shown: some View {
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous)
        return Color.clear
            .overlay {
                if let picture { picture.make() } else { RoomsLayoutDrawing(tiles: drawing) }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Brand.honey, lineWidth: 3) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Next: \(next.readyTitle)")
    }

    /// Who or what on one line, shortened in the middle if it must be, and that it waits on the next: a long name
    /// never pushes "Waiting a moment" off.
    @ViewBuilder private func reason(_ why: String) -> some View {
        if let cut = why.range(of: ". ", options: .backwards) {
            VStack(spacing: 0) {
                Text(why[..<cut.lowerBound] + ".")
                Text(why[cut.upperBound...])
            }
        } else {
            Text(why)
        }
    }

    /// What is next dropped a moment ago: the button is off and says so in its own place, so nothing moves.
    @ViewBuilder private var button: some View {
        if let why = next.blocked {
            reason(why).font(.rooms(.small)).foregroundStyle(Brand.muted)
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, RoomsSpace.x3)
                .frame(maxWidth: .infinity)
                .frame(height: RoomsButtonSize.regular.height)
                .background(Brand.surface, in: Capsule())
                .roomsFrameProbe("switch")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(RoomRecordingNext.switchTo), not yet. \(why)")
                .accessibilityAddTraits(.isButton)
        } else {
            Button(action: take) {
                HStack(spacing: RoomsSpace.x2) {
                    Text(RoomRecordingNext.switchTo)
                    Image(systemName: "return").imageScale(.small).opacity(0.75).accessibilityHidden(true)
                }
            }
            .buttonStyle(RoomsPillStyle(filled: true, fillsWidth: true))
            .keyboardShortcut(returnTakes ? .defaultAction : nil)
            .roomsFrameProbe("switch")
            .accessibilityLabel("\(RoomRecordingNext.switchTo): \(next.readyTitle)")
        }
    }
}

/// A part of the panel\u{2019}s page: its name, "Go back" at the end of that line, and under it what a press does, or
/// why Next was cleared. Always the same height: two lines are kept for the second.
struct RoomPanelSection: View {
    let title: String
    var detail: String? = nil
    var goBack: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: RoomsSpace.x2) {
                Text(title).font(.rooms(.body, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                // Drawn over the line, so it is as tall with it as without.
                if let goBack {
                    Color.clear.frame(width: 76, height: 1).overlay(alignment: .trailing) {
                        Button(action: goBack) {
                            HStack(spacing: RoomsSpace.x1) {
                                Image(systemName: RoomsSymbol.undo).imageScale(.small)
                                Text("Go back")
                            }
                            .font(.rooms(.small, .semibold)).fixedSize()
                            .padding(.vertical, 6).padding(.horizontal, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Brand.liveText)
                        .accessibilityLabel(RoomRecordingNext.goBack)
                    }
                }
            }
            if let detail {
                Text(detail).font(.rooms(.small)).roomsQuietWords()
                    .lineLimit(2, reservesSpace: true).truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Under the tiles, a row to its own page. Deep green while one person is what is recorded, the yellow edge while
/// one is got ready; their name says which.
struct RoomOnePersonRow: View {
    var on: String? = nil
    var ready: String? = nil
    let open: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous)
        Button(action: open) {
            HStack(spacing: RoomsSpace.x2) {
                Text(RoomRecordingNext.onePerson).font(.rooms(.body, .semibold)).fixedSize()
                Spacer(minLength: RoomsSpace.x2)
                if let name = ready ?? on {
                    Text(name).font(.rooms(.small)).lineLimit(1).truncationMode(.middle).opacity(0.8)
                }
                Image(systemName: RoomsSymbol.chevronRight).imageScale(.small).accessibilityHidden(true)
            }
            .foregroundStyle(on != nil && ready == nil ? Brand.onAct : Brand.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(on != nil && ready == nil ? Brand.act : Brand.surface, in: shape)
            .overlay { if ready != nil { shape.strokeBorder(Brand.honey, lineWidth: 3) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .roomsFrameProbe(RoomRecordingNext.onePerson)
        .accessibilityLabel(RoomRecordingNext.onePerson)
        .accessibilityValue(ready.map { "\(RoomRecordingNext.nextTitle): \($0)" } ?? on.map { "On now: \($0)" } ?? "")
    }
}
