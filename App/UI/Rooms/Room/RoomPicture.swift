//
//  RoomPicture.swift
//  Greenroom Rooms
//
//  The picture, a message in its place, the small pill, and the card that says what is being recorded.
//

import SwiftUI

/// The whiteboard is the room's picture while it is shared: you draw straight on it. The app sets the live one.
enum RoomBoard {
    @MainActor static var live: ((_ alone: Bool) -> AnyView)?
}

extension EnvironmentValues {
    /// Set while the room\u{2019}s picture is cropped to fill: what is laid over it by its place in the program keeps to
    /// what can be seen (`RoomMarkPlace`).
    @Entry var roomsPictureSeen: RoomPictureSeen? = nil
}

/// The picture, placed by `RoomPictureFrame`: in its own 16 by 9 shape, or your camera alone cropped to fill,
/// or a message in all the space.
struct RoomPicture<Picture: View>: View {
    let model: RoomModel
    let actions: RoomActions
    /// The height the control bar takes at the bottom.
    var barRoom: CGFloat = 0
    @ViewBuilder var picture: () -> Picture
    /// The recording\u{2019}s picture, for the fade of the count down with Reduce Motion (without it the picture moves).
    var willRecord: AnyView? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var kind: RoomPictureFrame.Kind {
        model.framesRecording ? .whole : model.notice != nil ? .message : model.fillsPicture ? .camera : .whole
    }

    /// The recorded frame's own edge is up: not on the call's stand-in, nor on your view while the recording has a
    /// layout of its own (the Recording panel has the edge then).
    private var showsEdge: Bool { model.framesRecording && !model.callVideo && model.separate == nil }

    var body: some View {
        // Sized here, so the live picture stays the same view when its shape changes.
        GeometryReader { space in
            let place = RoomPictureFrame.place(in: space.size, kind: kind, barRoom: barRoom)
            // The bar is on a filling picture only as far as the picture reaches under it.
            let covered = model.showsControls ? max(0, place.maxY - (space.size.height - barRoom)) : 0
            let seen = model.fillsPicture && model.notice == nil
                ? RoomPictureSeen(frame: place.size, covered: covered) : nil
            box.frame(width: place.width, height: place.height)
                // Over the picture only: nothing around it is dimmed.
                .overlay {
                    ZStack {
                        if reduceMotion && model.countsDownToAnotherPicture, let willRecord {
                            willRecord.clipShape(shape).allowsHitTesting(false).transition(.opacity)
                        }
                    }
                    .animation(.easeInOut(duration: 0.3), value: model.countsDownToAnotherPicture)
                }
                // The questions page\u{2019}s emoji, up the right inside edge, above the bar (messages are at the top).
                .overlay(alignment: .bottomTrailing) {
                    if model.countdown == nil && model.notice == nil {
                        RoomReactionEdge(groups: model.crowd)
                            .padding(.bottom, model.pictureClearsBar ? 0 : barRoom)
                    }
                }
                .overlay {
                    if let filled = model.screenFilled, model.notice == nil {
                        RoomScreenFilledCard(place: filled, fold: actions.fold)
                    }
                }
                // Yours alone: names the tile that is what participants get, while the program draws one.
                .overlay {
                    if model.showsParticipantsTile { RoomParticipantsTile.live?(actions.openPeopleSee) }
                }
                .overlay {
                    if let seconds = model.countdown {
                        RoomCountdown(seconds: seconds, cancel: actions.cancelCountdown,
                                      willBeRecorded: model.countsDownToAnotherPicture)
                    }
                }
                // Says what the red edge means. It sits on the edge, half above the picture, so it covers no one; it
                // is the window's own and is never part of the picture that is recorded or sent.
                .overlay(alignment: .top) {
                    if showsEdge && model.isRecording {   // not during the countdown: nothing is recorded yet
                        RoomEdgeLabel(paused: model.recording?.paused == true, action: actions.toggleRecordingCard)
                            .offset(y: -RoomEdgeLabel.height / 2)
                            .transition(.opacity)
                    }
                }
                // The recording differs from this picture and its panel is away: said on the picture, the window's own.
                .overlay(alignment: .top) {
                    if let words = model.offScreenLayoutWords, !model.countsDownToAnotherPicture {
                        RoomPicturePill(words, icon: RoomsSymbol.layout, spoken: "\(words). Open Recording layout",
                                        action: actions.openRecordingLayout)
                            .padding(.top, RoomsSpace.x3)
                    }
                }
                .environment(\.roomsPictureSeen, seen)
                .position(x: place.midX, y: place.midY)
        }
    }

    private var box: some View {
        // Behind the picture alone, and short of its edge: at the edge it shows as a line round any empty corner.
        Color.clear
            .background(shape.inset(by: 1).fill(Brand.stageDark))
            .overlay {
                if let notice = model.notice {
                    ZStack {
                        Brand.quietDeep
                        PictureMessage(notice: notice, actions: actions)
                    }
                } else if model.boardUp {
                    // The program underneath has the others\u{2019} tiles; the board you draw on covers its own place in it.
                    picture().overlay {
                        RoomBoard.live?(!model.hasRemote || model.callVideo).background(RoomMorphMark(kind: .over(corner: 0)))
                    }
                        .aspectRatio(16.0 / 9, contentMode: .fit)
                } else {
                    picture().aspectRatio(16 / 9, contentMode: model.fillsPicture ? .fill : .fit)
                }
            }
            .clipShape(shape)
            .overlay {
                if showsEdge {
                    shape.strokeBorder(Brand.red, lineWidth: 3).accessibilityHidden(true)
                } else if model.boardUp {
                    // A white board on a white window still has an edge.
                    shape.strokeBorder(Brand.line, lineWidth: 1).accessibilityHidden(true)
                }
            }
            .contentShape(shape)
            .background(RoomMorphMark(kind: .box(corner: model.framesRecording ? 20 : RoomsCorner.panel)))
            // The live picture says so itself, at its first frame.
            .roomsPicture(ready: model.notice.map { $0.kind != .opening } ?? false)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: model.framesRecording ? 20 : RoomsCorner.panel, style: .continuous)
    }
}

/// The red pill on the recorded picture's edge.
struct RoomEdgeLabel: View {
    static let height: CGFloat = 24

    let paused: Bool
    let action: () -> Void

    var body: some View {
        let words = paused ? "Paused" : "Recording this picture"
        Button(action: action) {
            Text(words).font(.rooms(.small, .semibold))
                .foregroundStyle(Brand.onAct)
                .padding(.horizontal, RoomsSpace.x3)
                .frame(height: Self.height)
                .background(Brand.red, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .background(RoomMorphMark(kind: .over(corner: Self.height / 2)))
        .accessibilityLabel("\(words). Being recorded")
    }
}

/// A small white pill: in the title bar, or on a picture.
struct RoomPicturePill: View {
    let title: String
    let icon: String
    let spoken: String
    var words = true
    let action: () -> Void

    init(_ title: String, icon: String, spoken: String, words: Bool = true, action: @escaping () -> Void) {
        self.words = words
        self.title = title
        self.icon = icon
        self.spoken = spoken
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                RoomsIcon(icon, small: true)
                if words { Text(title).font(.rooms(.small, .semibold)) }
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(Brand.surface).shadow(color: Brand.shadow, radius: 16, y: 10))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .background(RoomMorphMark(kind: .over(corner: 18)))
        .accessibilityLabel(spoken)
    }
}

/// The card beside the picture: the picture and the sounds going into the take.
struct RoomRecordingCard: View {
    let model: RoomModel
    let actions: RoomActions
    @Environment(\.roomsKeys) private var keys

    var body: some View {
        let paused = model.recording?.paused == true
        RoomSidePanel(title: paused ? "Paused" : RoomPanel.takeSounds.title, escapes: model.countdown == nil,
                      onClose: actions.closeRecordingCard) { page(paused: paused) }
    }

    private func page(paused: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomsSpace.x5) {
                if let info = model.recordingInfo {
                    part("Picture") {
                        Text(info.picture)
                        if info.differs {
                            Text("Your screen differs while a participant\u{2019}s video arrives. This is the recorded picture.")
                                .foregroundStyle(Brand.amber)
                        }
                    }
                    part("Sound") {
                        ForEach(info.sounds) { line in
                            HStack(spacing: RoomsSpace.x2) {
                                Text(line.text).foregroundStyle(line.missing ? Brand.red : Brand.ink)
                                Spacer(minLength: 0)
                                if let level = line.level { meter(level) }
                                if let phone = line.turnOffPhone {
                                    QuietButton("Turn off", size: .small, spoken: "Turn off \(line.text)") {
                                        actions.setPhoneMic(phone, false)
                                    }
                                }
                            }
                        }
                    }
                }
                if model.recordingInfo?.keepsSeparately == true {
                    Text("Each camera, screen and voice is also kept on its own, so you can change the picture later.")
                        .foregroundStyle(Brand.muted)
                }
                QuietButton("Mark this moment", size: .small, spoken: "Mark this moment, Command B",
                            action: actions.markMoment)
                if paused {
                    MainButton("Resume", size: .small, action: actions.resume)
                } else {
                    QuietButton("Pause", size: .small, spoken: "Pause recording", action: actions.pause)
                }
                QuietMenuButton(RoomClipRules.title) {
                    roomsBarRows(RoomBarMenus.clipChoices(actions, keys: keys), level: { _ in nil }, bars: { _ in })
                }
            }
            .font(.rooms(.small))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RoomsSpace.x3)
        }
    }

    private func part<Lines: View>(_ title: String, @ViewBuilder lines: () -> Lines) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            Text(title).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
            VStack(alignment: .leading, spacing: RoomsSpace.x3) { lines() }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        }
    }

    private func meter(_ level: Double) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Brand.quietDeep)
            Capsule().fill(Brand.live).frame(width: 48 * level)
        }
        .frame(width: 48, height: 6)
        .accessibilityLabel("Level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}
