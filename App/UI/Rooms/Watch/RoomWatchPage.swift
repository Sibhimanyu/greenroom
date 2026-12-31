//
//  RoomWatchPage.swift
//  Greenroom Rooms
//
//  One recording: large, with one pill to play it, its name and facts under it, and one More button.
//  Space plays and pauses, the arrows step and set the volume, J K L, F for full screen, Escape to go back.
//

import AppKit
import SwiftUI

/// The whole Watch page, its title bar included.
struct RoomWatchPage: View {
    let watch: RoomWatch
    /// The delete question is up: the keys are its own.
    var questionUp = false
    let actions: RoomActions
    /// A render's pointer on the reactions graph, in seconds.
    var reactionPointer: Double? = nil

    @StateObject private var player = RoomPlayer()
    @State private var renaming = false
    @State private var fullScreen = false
    @State private var tookTheWindow = false
    @State private var keys = RoomWatchKeys()
    @ObservedObject private var door = RoomsEditorDoor.shared
    /// "See the original": the recording as it was.
    @State private var original = false
    @State private var building: Task<Void, Never>?
    @State private var cannotShow = false
    /// "Copy link" found no link to copy.
    @State private var linkOff = false
    /// Read from the disk when the recording is loaded, not on every redraw.
    @State private var edited = false
    /// The Feedback list beside the picture was closed.
    @State private var listShut = false
    /// The clips panel was closed.
    @State private var clipsShut = false
    /// The clip in the picture, in place of the recording.
    @State private var playingClip: String?
    /// The reactions graph is open: shut until asked for, and remembered on this Mac.
    @AppStorage("roomsWatchReactions") private var reactionsOpen = false
    /// The graph has the keyboard: the arrows are its own.
    @State private var onGraph = false

    private var feedback: [RoomWatchDot] { dots.filter(\.isFeedback) }
    private var listUp: Bool { !listShut && !feedback.isEmpty }
    private var clips: [RoomClipRow] { watch.problem == nil ? watch.clips : [] }
    private var clipsUp: Bool { !clipsShut && !clips.isEmpty }
    /// A session with no full video has its first clip in the picture until another is asked for.
    private var held: Bool { !watch.recording.holds.isEmpty }
    private var clip: RoomClipRow? {
        clips.first { $0.id == playingClip && $0.file != nil } ?? (held ? clips.first { $0.file != nil } : nil)
    }

    private var recording: RoomRecording { watch.recording }

    private var problem: RoomWatchProblem? { watch.problem ?? (player.failed && playingClip == nil ? .damaged : nil) }

    private var editing: (file: URL, page: (URL, String, RoomActions, @escaping () -> Void) -> AnyView)? {
        guard door.editing == recording.id, watch.problem == nil, let file = watch.file, let page = door.page else { return nil }
        return (file, page)
    }

    var body: some View {
        Group {
            if let editing {
                editing.page(editing.file, recording.name, actions) { door.editing = nil }
            } else {
                watching
            }
        }
        .onChange(of: door.editing) { _, id in
            if id == recording.id { player.stop(); leaveFullScreen() } else { load() }
        }
        .onDisappear { door.editing = nil }
    }

    private var watching: some View {
        VStack(spacing: 0) {
            if !fullScreen { titleBar }
            HStack(spacing: RoomsSpace.x3) {
                picture
                if (listUp || clipsUp) && !fullScreen {
                    VStack(spacing: RoomsSpace.x3) {
                        if clipsUp {
                            RoomWatchClips(clips: clips, playing: playingClip == nil ? nil : clip?.id, recording: recording.id, actions: actions,
                                           play: playClip) { clipsShut = true }
                        }
                        if listUp {
                            RoomWatchFeedbackList(dots: feedback, seek: seekRecording) { listShut = true }
                        }
                    }
                    .frame(width: 300)
                }
            }
            .padding(.horizontal, fullScreen ? 0 : RoomsLayout.pageEdge)
            if !fullScreen { underneath }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(fullScreen ? Brand.night : .clear)
        .background(RoomPageWindow { [keys] in keys.window = $0 })
        .onAppear {
            load()
            keys.start(handle)
        }
        .onChange(of: watch.file) { _, _ in load() }
        .onChange(of: watch.problem) { _, _ in load() }
        .onChange(of: recording.id) { _, _ in renaming = false; original = false; linkOff = false; playingClip = nil; clipsShut = false }
        // The clip in the picture was deleted: the recording comes back.
        .onChange(of: watch.clips) { _, _ in
            guard let id = playingClip, !watch.clips.contains(where: { $0.id == id }) else {
                if held { load() }
                return
            }
            playingClip = nil
            load()
        }
        .onDisappear {
            building?.cancel()
            keys.stop()
            player.stop()
            leaveFullScreen()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            fullScreen = false
            tookTheWindow = false
        }
    }

    /// The edited recording plays edited; "see the original" plays the file itself.
    private func load() {
        building?.cancel()
        cannotShow = false
        if let video = clip?.file {
            edited = false
            player.load(video)
            // One that opens with the page waits to be played, as a recording does.
            if playingClip != nil { player.play() }
            return
        }
        let file = watch.problem == nil ? watch.file : nil
        edited = file.map(door.isEdited) ?? false
        guard let file, edited, !original else { return player.load(file) }
        player.stop()
        building = Task {
            do {
                let item = try await door.item(file)
                if !Task.isCancelled { player.show(item) }
            } catch {
                // What can be shown is shown, and the line says it is the original.
                if !Task.isCancelled { cannotShow = true; player.load(file) }
            }
        }
    }

    private func playClip(_ id: String) {
        let again = playingClip == id
        playingClip = id
        load()
        if again { player.play() }
    }

    /// A point of the recording: a clip in the picture makes way for it.
    private func seekRecording(_ seconds: Double) {
        if playingClip != nil {
            playingClip = nil
            load()
        }
        player.seek(to: seconds)
    }

    private var titleBar: some View {
        RoomsTitleBar {
            TitleButton(title: watch.backTitle, icon: RoomsSymbol.back, spoken: "Back to \(watch.backTitle)",
                        action: actions.leaveWatch)
        } center: {
            EmptyView()
        } trailing: {
            EmptyView()
        }
    }

    // MARK: The picture

    private var picture: some View {
        ZStack(alignment: .bottom) {
            if let problem {
                Brand.quiet
                message(problem).roomsOnCard()
            } else {
                Brand.night
                if watch.file != nil || held {
                    RoomPlayerPicture(player: player.player)
                        .onTapGesture { player.toggle() }
                        .accessibilityLabel("The recording")
                } else {
                    // Sample data: the drawing that stands for it.
                    RoomStillTile(id: recording.id, still: recording.still)
                }
                pill
                    .padding(.horizontal, RoomsSpace.x5)
                    .padding(.bottom, 22)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: fullScreen ? 0 : RoomsCorner.panel, style: .continuous))
    }

    @ViewBuilder private func message(_ problem: RoomWatchProblem) -> some View {
        switch problem {
        case .saving:
            RoomsPictureMessage(title: "Saving", text: "It plays here by itself when it is ready.")
        case .missing:
            RoomsPictureMessage(title: "This recording is not there any more", text: "Its file was moved or deleted.",
                                button: "Back", action: actions.leaveWatch)
        case .cloudOnly:
            // Deleted there: there is nothing to download.
            RoomsPictureMessage(title: watch.gone ?? watch.sharedBy.map { $0.isEmpty ? "This recording was shared with you" : "\($0) shared this with you" }
                                    ?? "This recording is only in your cloud",
                                text: watch.gone != nil ? "There is no copy of it on this Mac." : watch.note.isEmpty ? "Download it to watch it here." : watch.note,
                                button: watch.gone == nil ? "Download" : "Back", buttonIsMain: watch.gone == nil) { watch.gone == nil ? actions.downloadRecording(recording.id) : actions.leaveWatch() }
                .overlay(alignment: .bottom) {
                    if let line = watch.anyoneLine {
                        VStack(spacing: RoomsSpace.x3) {
                            Text(line).font(.rooms(.heading)).foregroundStyle(Brand.ink2).multilineTextAlignment(.center)
                                .frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true)
                            QuietButton("Turn off the link for anyone") { actions.stopAnyoneLink(recording.id) }
                        }
                        .padding(.bottom, RoomsSpace.x5)
                    }
                }
        case .downloading:
            RoomsPictureMessage(title: "Downloading, \(watch.note)", text: "You can leave this page. It goes on.")
        case .away:
            RoomsPictureMessage(title: "This recording is on a drive that is away", text: watch.note,
                                button: "Back", action: actions.leaveWatch)
        case .otherPlayer:
            RoomsPictureMessage(title: "This recording opens in another app", text: "It is an MKV video.",
                                button: "Show in Finder") { actions.showInFinder(recording.id) }
        case .damaged:
            RoomsPictureMessage(title: "This recording can\u{2019}t be played", text: "Its file is damaged or unfinished.",
                                button: "Show in Finder") { actions.showInFinder(recording.id) }
        }
    }

    // MARK: The pill

    /// The player's numbers, else the list's on sample data.
    private var time: Double { watch.file == nil && !held ? 724 : player.time }
    private var total: Double { watch.file == nil && !held ? 2900 : player.duration }

    private var pill: some View {
        HStack(spacing: RoomsSpace.x3) {
            Button(action: player.toggle) {
                RoomsIcon(player.isPlaying ? RoomsSymbol.pause : RoomsSymbol.play)
                    .foregroundStyle(Brand.onAct)
                    .frame(width: 44, height: 44)
                    .background(Brand.act, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            clock(time)
            RoomScrubber(time: time, total: total, seek: player.seek)
                .overlay { RoomWatchDots(dots: dots, total: total, seek: player.seek) }
                .modifier(RoomWatchReactionsAbove(reactions: reactions, total: total, open: reactionsOpen,
                                                  seek: player.seek, focused: $onGraph, pointer: reactionPointer))
            clock(total)
            if !reactions.isEmpty { RoomWatchReactionsButton(reactions: reactions, open: $reactionsOpen) }
            Button(action: player.nextSpeed) {
                Text("\(speedWords)\u{00D7}").font(.rooms(.small, .semibold))
                    .frame(minWidth: 34, minHeight: 34)
            }
            .buttonStyle(RoomsHoverStyle())
            .accessibilityLabel("Speed \(speedWords) times")
            HStack(spacing: RoomsSpace.x1) {
                iconButton(player.isMuted || player.volume == 0 ? "speaker.slash" : "speaker.wave.2",
                           player.isMuted ? "Sound on" : "Mute") { player.setMuted(!player.isMuted) }
                RoomScrubber(time: Double(player.isMuted ? 0 : player.volume), total: 1, label: "Volume", step: 0.1) {
                    player.setVolume(Float($0))
                }
                .frame(width: 56)
            }
            iconButton(fullScreen ? "arrow.down.right.and.arrow.up.left" : RoomsSymbol.open,
                       fullScreen ? "Leave full screen" : "Full screen", action: toggleFullScreen)
        }
        .padding(.leading, RoomsSpace.x2)
        .padding(.trailing, RoomsSpace.x4)
        .frame(height: 60)
        .background(Brand.surface, in: Capsule())
        .shadow(color: Brand.shadow, radius: 16, y: 10)
    }

    /// Where they are in what is playing: the edit has its own places.
    private var dots: [RoomWatchDot] {
        clip != nil ? [] : edited && !original && !cannotShow ? watch.editedDots : watch.dots
    }

    /// Where the reactions are in what is playing: none over a clip.
    private var reactions: [RoomWatchReaction] {
        clip != nil ? [] : edited && !original && !cannotShow ? watch.editedReactions : watch.reactions
    }

    private var speedWords: String {
        let value = player.speed
        return value == value.rounded() ? "\(Int(value))" : String(format: "%g", value)
    }

    private func clock(_ seconds: Double) -> some View {
        let words = RoomsClock.mmss(Int(seconds.rounded(.down)))
        return Text(RoomsDigits.steady(words, .small)).lineLimit(1).fixedSize()
    }

    private func iconButton(_ icon: String, _ spoken: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { RoomsIcon(icon).frame(width: 34, height: 34) }
            .buttonStyle(RoomsHoverStyle())
            .accessibilityLabel(spoken)
            .roomsTip(spoken, above: true)
    }

    // MARK: Under the picture

    private var underneath: some View {
        HStack(spacing: RoomsSpace.x4) {
            VStack(alignment: .leading, spacing: 3) {
                if renaming {
                    NewRoomStart(name: recording.name, size: .sheet, label: "Recording name") {
                        renaming = false
                        actions.renameRecording(recording.id, $0)
                    }
                    .frame(maxWidth: 420)
                } else {
                    Button { if buttons.contains(.rename) { renaming = true } } label: {
                        Text(recording.name).roomsHeading(.sheet).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(recording.name)
                    .accessibilityHint("Renames this recording")
                    .accessibilityAddTraits(.isHeader)
                }
                if !watch.line.isEmpty {
                    Text(watch.line).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                }
                if let note = recording.note, watch.problem == nil {
                    Text(note).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(2)
                }
                HStack(spacing: RoomsSpace.x1) {
                    Text(facts).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                    if held {
                        Text("\u{00B7} \(recording.holds)").font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                    } else if let clip {
                        Text("\u{00B7} The clip at \(clip.at),").font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                        RoomsLinkButton("see the recording") {
                            playingClip = nil
                            load()
                        }
                    } else if cannotShow {
                        Text("The edit can\u{2019}t be shown. This is the original.")
                            .font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                    } else if edited {
                        // Which of the two it is comes with the read: until then neither is claimed.
                        Text(original ? "\u{00B7} The original," : !watch.isRead ? "\u{00B7}" : watch.onlyReactions ? "\u{00B7} With reactions," : "\u{00B7} Edited,")
                            .font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                        RoomsLinkButton(!original ? "see the original"
                                        : watch.onlyReactions ? "see it with reactions" : "see the edited one") {
                            original.toggle()
                            load()
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            RoomYouTubeLine(recording: recording, actions: actions)
            if clipsShut && !clips.isEmpty {
                QuietButton("Clips") { clipsShut = false }
            }
            if listShut && !feedback.isEmpty {
                QuietButton("Feedback", icon: RoomsSymbol.notes) { listShut = false }
            }
            if !recording.cloudOnly {
                if buttons.contains(.edit) {
                    QuietButton("Edit", icon: "pencil") { door.editing = recording.id }
                }
                if buttons.contains(.send) {
                    MainButton("Send", icon: "paperplane") { actions.openSend(recording.id) }
                }
                if problem == .saving {
                    Text("Saving\u{2026}").font(.rooms(.body, .semibold)).foregroundStyle(Brand.muted)
                }
                if !more().isEmpty { moreButton }
            }
        }
        .padding(.leading, RoomsLayout.pageEdge + RoomsSpace.x3)
        .padding(.trailing, RoomsLayout.pageEdge + 4)
        .frame(height: 116)
    }

    private var buttons: [RoomShownRules.RecordingOffer] {
        held ? RoomShownRules.heldMenu(canDelete: recording.deleteBlocked == nil, hasReport: recording.hasReport) : RoomShownRules.recordingOffers(problem, canEdit: door.page != nil && watch.file != nil, hasLink: watch.canCopyLink,
                                       canDelete: recording.deleteBlocked == nil)
    }

    private var moreButton: some View {
            RoomsMenuButton(name: "More", rows: more) {
                RoomsIcon(RoomsSymbol.more)
                    .frame(width: 52, height: 42)
                    .background(Brand.quiet, in: Capsule())
                    .contentShape(Capsule())
            }
            .accessibilityLabel("More")
    }

    private var facts: String {
        let parts = [recording.when, recording.length, watch.size,
                     recording.place == "On this Mac" ? "" : recording.place].filter { !$0.isEmpty }
        return parts.joined(separator: " \u{00B7} ") + (linkOff ? " \u{00B7} \(RoomShownRules.linkOff)" : watch.linkCopied ? " \u{00B7} Link copied" : "")
    }

    func more() -> [RoomsMenuRow] {
        var here = recording
        here.problem = problem
        here.hasLink = watch.canCopyLink
        return roomsRecordingRows(here, actions: actions, asButtons: true, edited: { edited && !original },
                                  copied: { linkOff = $0 == RoomShownRules.linkOff }) { renaming = true }
    }

    // MARK: Full screen and keys

    private func toggleFullScreen() {
        if fullScreen { return leaveFullScreen() }
        fullScreen = true
        if let window = NSApp.keyWindow, !window.styleMask.contains(.fullScreen) {
            tookTheWindow = true
            window.toggleFullScreen(nil)
        }
    }

    private func leaveFullScreen() {
        fullScreen = false
        guard tookTheWindow else { return }
        tookTheWindow = false
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
    }

    /// True when the key was ours.
    private func handle(_ event: NSEvent) -> Bool {
        // Only this window's keys, and not while a question is up or words are being typed.
        guard let window = keys.window, event.window === window, NSApp.modalWindow == nil,
              !questionUp, !renaming, door.editing != recording.id, RoomsMenus.shared.open == nil,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              !(window.firstResponder is NSText) else { return false }
        if onGraph && [36, 49, 123, 124].contains(event.keyCode) { return false }
        // A control with the keyboard keeps Space and the arrows.
        if [49, 123, 124, 125, 126].contains(event.keyCode), RoomPageFocus.onControl(window) { return false }
        switch event.keyCode {
        case 53: if fullScreen { leaveFullScreen() } else { actions.leaveWatch() }
        case 49: player.toggle()
        case 123: player.skip(-5)
        case 124: player.skip(5)
        case 125: player.setVolume(player.volume - 0.1)
        case 126: player.setVolume(player.volume + 0.1)
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "j": player.skip(-10)
            case "k": player.pause()
            case "l": player.faster()
            case "f": toggleFullScreen()
            default: return false
            }
        }
        return true
    }
}
