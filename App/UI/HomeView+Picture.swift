//
//  HomeView+Picture.swift
//  Greenroom
//
//  Left side: the picture card, its two modes (Meeting / Recording), the preview footer and the mic bar.
//
//  Part of HomeView (split out of HomeView.swift; behaviour unchanged). The state lives in
//  HomeView itself; this file only holds the members, so they are not `private`.
//
import AVFoundation
import SwiftUI

extension HomeView {
    // MARK: Left: the picture

    var liveFrameReady: Bool { showLive && coordinator.shapePreviewAspect != nil }

    /// One card: the live picture, with the layout outlined on the screen in
    /// it (owner, 2026-11-16: no Picture / Screen switch).
    var pictureCard: some View {
        // The label sits above the picture, left-aligned with it; the picture
        // takes the screen's own shape (no bars) and the pair is centred in
        // the slot, which is as tall as the column.
        GeometryReader { geo in
            let fit = PreviewOutlineRules.fit(
                frameAspect, in: CGRect(x: 0, y: 0, width: geo.size.width,
                                        height: max(geo.size.height - Self.eyebrowSpace, 1)))
            VStack(alignment: .leading, spacing: Self.eyebrowGap) {
                eyebrow.frame(height: Self.eyebrowHeight)
                pictureFace(size: fit.size)
                previewFooter
            }
            .frame(width: fit.width, height: fit.height + Self.eyebrowSpace)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .frame(height: Self.rowHeight)
    }

    static let eyebrowHeight: CGFloat = 22
    static let eyebrowGap: CGFloat = 6
    static let footerHeight: CGFloat = 20
    /// Always reserved, so the picture does not change size when the row comes or goes.
    static var eyebrowSpace: CGFloat { eyebrowHeight + eyebrowGap * 2 + footerHeight }

    /// DESIGN.md eyebrow: mono, uppercase, .08em, 10pt, in the text green;
    /// the red dot says it is live. Only while there is a live picture (the
    /// space is kept either way, so the picture does not jump).
    @ViewBuilder var eyebrow: some View {
        if liveFrameReady {
            PreviewEyebrow(mode: modeBinding, modes: PreviewModeRules.modes(recordStyle: coordinator.meetingMode.isRecordStyle),
                           meetingSeesProgram: ShareDeliveryRules.meetingSeesProgram(coordinator.shareDeliveryState))
            .transition(.opacity)
        } else {
            Color.clear
        }
    }

    var modeBinding: Binding<PreviewMode> {
        Binding(get: { shownMode }, set: { previewMode = $0; PreviewModeMemory.mode = $0; syncModeFeeds() })
    }

    // MARK: The two modes (R25)

    /// R113: no camera the Stage can film (a paired phone that is away is not one): the one answer every Home chip reads.
    var noCameraDevice: Bool { coordinator.cameraInUse(among: cameras).id == nil }

    var previewCamera: PreviewCamera {
        if noCameraDevice || cameraAccess == .denied || cameraAccess == .restricted { return .noDevice }
        return coordinator.cameraIsOff ? .videoOff : .live
    }

    var modeInputs: PreviewModeRules.Inputs {
        PreviewModeRules.Inputs(
            camera: previewCamera, sharing: coordinator.ownShareStatus.isGreenroomShare,   // R114.3: a share Zoom ended is not shown as shared
            screenReady: coordinator.shareTarget.kind == .whiteboard || screenAllowed,
            session: coordinator.sessionMode,
            screenAspect: modeFeeds.screen.map { $0.size.height > 0 ? $0.size.width / $0.size.height : 16.0 / 9.0 } ?? 16.0 / 9.0)
    }

    /// R36.3: Record mode previews the Recording only.
    var shownMode: PreviewMode {
        PreviewModeRules.mode(recordStyle: coordinator.meetingMode.isRecordStyle, remembered: previewMode)
    }

    /// R106: what the shown tab draws (the separate pieces, or the program with or without chat and reactions).
    var shownPicture: PreviewModeRules.Picture {
        PreviewModeRules.picture(shownMode, meetingSeesProgram: ShareDeliveryRules.meetingSeesProgram(coordinator.shareDeliveryState))
    }

    /// The shown tab draws the program picture (the Recording tab, or the Meeting tab In my video).
    var showsProgram: Bool { shownPicture != .board }

    /// R84: what the program draws right now (its shot, sources, camera shape), nil while no program is up.
    var onAir: ProgramCompositor.OnAir? { coordinator.program?.onAirNow() }

    /// R84: the boxes the arranger outlines: the very rectangles the program draws, through the program's own resolver and
    /// camera shape (`ShotOutlineRules`), whichever mode. Without a program there is nothing drawn, so the design's own boxes.
    func arrangeOutlines(for design: ShotDesign?) -> [ShotOutlineRules.Outline] {
        if let live = onAir {
            return ShotOutlineRules.outlines(of: live.shot, sources: live.sources, cameraShape: live.cameraShape, cameraCount: live.cameraCount)
        }
        return design.map { ShotOutlineRules.outlines(of: $0) } ?? []
    }

    /// R61.5: the Record pieces in the current combination, back to front, for the arranger on the preview.
    var recordArrangeItems: [ArrangeItem] {
        guard RecordArrangementRules.isArrangeable(coordinator.recordCombo) else { return [] }   // R119: nothing to drag
        let design = RecordArrangementRules.design(combo: coordinator.recordCombo, arrangement: coordinator.recordArrangement)
        let outlines = arrangeOutlines(for: design)
        return outlines.compactMap { o in
            guard let piece = RecordPiece(boxID: o.id) else { return nil }
            return ArrangeItem(id: piece.rawValue, title: piece.title, rect: o.rect, isOnTop: o.id == outlines.last?.id,
                               tile: PreviewBoxTargetRules.tile(piece: piece))
        }
    }

    /// R61.8: Meeting mode's scene being arranged: the design on air, verbatim (or the starting scene before a program).
    var meetingArrangeScene: ShotDesign? {
        // R115.2: the scene it starts on is the one answer (`recordingStart`), which already knows Scenes off.
        MeetingArrangeRules.editedScene(session: coordinator.sessionMode, liveShot: onAir?.shot,
                                        startsOnID: coordinator.recordingStart.id, library: coordinator.shotLibrary)
    }

    var meetingArrangeItems: [ArrangeItem] {
        guard let scene = meetingArrangeScene else { return [] }
        let outlines = arrangeOutlines(for: scene)
        return outlines.map { ArrangeItem(id: $0.id, title: $0.role.title, rect: $0.rect, isOnTop: $0.id == outlines.last?.id,
                                       tile: PreviewBoxTargetRules.tile(role: $0.role, source: $0.source)) }
    }

    /// R82: open one dock tile's own pop-out (the same one its button opens, anchored under it), closing any other.
    func openTilePanel(_ tile: HomeDockRules.Tile) {
        cameraOpen = tile == .camera; micOpen = tile == .microphone; shareOpen = tile == .share
        layoutOpen = tile == .layout; recordOpen = tile == .record; moreOpen = tile == .more
        questionsOpen = false
    }

    /// The Meeting tab's board: what Zoom gets (R57.3). The Recording tab has none: it shows the program's own picture (R62.1).
    var meetingBoard: PreviewBoard { PreviewModeRules.meeting(modeInputs) }

    /// Attach the plain camera and the screen only while the Meeting tab draws them, and only while the card is live. Tell the
    /// coordinator Home's preview is a viewer of the program (R62.2) while it is shown, and feeds from it on the Recording tab.
    /// R117: everything `syncModeFeeds` reads. Watched as one value (HomeView's `onChange`), so a new input added here
    /// is followed without anyone remembering to add a trigger.
    struct ModeFeedInputs: Equatable {
        var board: PreviewBoard
        var picture: PreviewModeRules.Picture
        var seen: Bool
        var ready: Bool
    }

    var modeFeedInputs: ModeFeedInputs {
        ModeFeedInputs(board: meetingBoard, picture: shownPicture, seen: showLive && windowSeen, ready: liveFrameReady)
    }

    func syncModeFeeds() {
        modeFeeds.onCameraSource = { [weak coordinator] c in
            if let c { coordinator?.previewWantsSecondCamera(target: c) } else { coordinator?.previewReleasedSecondCamera() }
        }
        let inputs = modeFeedInputs
        let b = inputs.board
        let picture = inputs.picture
        let seen = inputs.seen
        let on = seen && inputs.ready && picture == .board
        modeFeeds.sync(stage: on ? coordinator.stage : nil, needsCamera: b.needsCameraFeed, needsScreen: b.needsScreenFeed)
        coordinator.setHomePreview(visible: seen, picture: picture)
    }

    /// Under the Start button, before Start only: is the microphone hearing me (R27).
    /// It sits in the column (owner, 2026-12-14: not under the picture, where it
    /// took height the row did not have); its space is always kept so the
    /// column never shifts when it comes or goes.
    @ViewBuilder var micBar: some View {
        if MicBarRules.showsBar(homeShown: coordinator.mainPage.isHome, sessionRunning: coordinator.isRunning) {
            LiveMicBar(face: micBarFace, deviceName: micBarName, monitor: barListening ? meter : nil)
                .frame(height: MicBarView.height)
                .padding(.top, Self.micGap)
        } else {
            Color.clear.frame(height: MicBarView.height + Self.micGap)
        }
    }

    /// What of the canvas the picture shows: the shared content when there
    /// is some, else all of it. Nothing to crop until the picture is up.
    var previewCrop: CGRect {
        guard liveFrameReady else { return PreviewFrameRules.crop(content: nil, presenter: false) }
        return PreviewFrameRules.crop(content: coordinator.shapePreviewContent,
                                      presenter: coordinator.stageLayout.cameraShape == .presenterLarge)
    }

    var frameAspect: CGFloat {
        // The program picture (Record, Stage, the Recording tab, the Meeting tab In my video) IS the recording: one fixed
        // 16:9 canvas, never trimmed to the shared content. Its card keeps that shape whatever is or is not in it yet
        // (owner, 2026-12-15: in Stage, before any slide, the trimmed shape ran the card off the window).
        if showsProgram { return PreviewFrameRules.programAspect }
        let canvasAspect = coordinator.shapePreviewAspect.map { $0.width / max($0.height, 1) } ?? 16.0 / 9.0
        return aspectKnown ? PreviewFrameRules.aspect(canvasAspect: canvasAspect, crop: previewCrop)
            : Self.defaultPictureAspect
    }

    /// A picture whose shape is real: up, and (for a screen share) with its
    /// content rect known. Until then the card keeps its last shape.
    var aspectKnown: Bool {
        if showsProgram { return true }   // a fixed shape: known before the first frame
        return liveFrameReady && !PreviewFrameRules.awaitingContent(
            capturesScreen: coordinator.shareTarget.kind.capturesScreen,
            presenter: coordinator.stageLayout.cameraShape == .presenterLarge,
            content: coordinator.shapePreviewContent)
    }

    /// The row under the picture, from the layout in effect (the same resolver
    /// Start uses, against the displays connected now); nil when it places no windows.
    var previewRow: PreviewSecondDisplayRules.Row? {
        guard let template = coordinator.layoutLibrary.active else { return nil }
        // ADR 0002: only what is placed now counts, so pieces on a second display that is not
        // connected do not make a row.
        let result = LayoutResolver.resolve(
            template, screens: LayoutEngine.connectedScreens(),
            primaryHeight: DisplayResolver.mainDisplayScreen()?.frame.height ?? 0)
        let beyondMain = result.placed.filter { $0.slot != .main }
        return PreviewSecondDisplayRules.row(
            for: template, secondPieceIsMeeting: beyondMain.map { $0.piece.kind.isMeeting },
            extraDisplays: Set(beyondMain.compactMap { $0.slot.extraIndex }).count, placedPieceCount: result.placed.count)
    }

    /// Under the picture, never over it: the second-display note, and the
    /// same Show on screen the Layouts page and the Layout tile use.
    @ViewBuilder var previewFooter: some View {
        // Stage has no workspaces (stage-mode S2.2): no room, second-display or Show on screen line from one.
        let template = mode == .stage ? nil : coordinator.layoutLibrary.active
        let room = template.flatMap {
            RoomDisplayNote.note(for: $0, connectedDisplays: displays.count, isMirrored: DisplayResolver.hasMirroredDisplay())
        }
        // R36.2: one note at a time: the audience screen, then the share hint, then the second display. The room
        // note stands on its own, so a layout that places no window still says its Projector has no display.
        if let template, let footer = ShareHintRules.footer(
            hasRow: previewRow != nil, room: room?.text,
            hint: ShareHintRules.hint(kind: coordinator.shareTarget.kind, appName: shareAppName),
            secondDisplay: previewRow?.note) {
            HStack(spacing: 8) {
                switch footer.note {
                case .room:
                    // R15.2: calm, amber small text; Start is never blocked.
                    if let room {
                        Label(room.text, systemImage: "display")
                            .font(.system(size: 11)).foregroundStyle(Brand.netText).lineLimit(1)
                            .help(RoomDisplayNote.hint)
                        Button("Open Displays settings") {
                            if let url = URL(string: RoomDisplayNote.openDisplaysSettingsURL) { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(.link).font(.system(size: 11))
                    }
                case let .hint(text):
                    Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        .truncationMode(.tail).help(text)
                case let .secondDisplay(note):
                    Label(note, systemImage: "display")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                case nil:
                    meetingSceneLine
                }
                Spacer(minLength: 0)
                sceneResetLink
                if footer.showsOutline {
                    Button {
                        LayoutPageContent.showOnScreen(template,
                                                       canMoveApps: AppWindowManager.hasAccessibilityPermission)
                    } label: {
                        Label(VisibilitySymbol.showOnScreen.words, systemImage: VisibilitySymbol.showOnScreen.name)
                            .font(.system(size: 11, weight: .medium))
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Show on screen: outline where each window of this workspace will go")
                    .accessibilityLabel(VisibilitySymbol.showOnScreen.words)
                }
            }
            .frame(height: Self.footerHeight)
        } else {
            HStack { meetingSceneLine; Spacer(minLength: 0); sceneResetLink }.frame(height: Self.footerHeight)
        }
    }

    /// R136: which scene everyone in the meeting gets, while they get one.
    @ViewBuilder var meetingSceneLine: some View {
        if let line = PreviewModeRules.sceneLine(shownMode, meetingSeesProgram: ShareDeliveryRules.meetingSeesProgram(coordinator.shareDeliveryState),
                                                 sceneName: coordinator.recordingStart.name) {
            Text(line).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                .help("Share is set to \(ShareDelivery.inMyVideo.title): \(ShareDelivery.inMyVideo.detail)")
        }
    }

    /// R61.10: "Reset Me" (or the scene's name) while the Recording preview arranges a built-in scene that was edited.
    @ViewBuilder var sceneResetLink: some View {
        if showsProgram, let scene = meetingArrangeScene,
           let title = MeetingArrangeRules.resetTitle(scene: scene, library: coordinator.shotLibrary) {
            Button(title) {
                coordinator.editShotLibrary(title) { _ = $0.reset(scene.id) }
            }
            .buttonStyle(.link).font(.system(size: 11))
            .help("Put \(scene.name) back the way it came")
        }
    }

    func pictureFace(size: CGSize) -> some View {
        ZStack {
            // Plain black fills the whole card in every state, so the picture
            // fades in from it on show and out to it on hide or quit, and
            // nothing else ever flashes between (owner, 2026-11-24).
            Color.black
            if liveFrameReady {
                if showsProgram {
                    // R62.1: the Recording tab (and the Meeting tab In my video, R106) shows ONLY the program's own picture; every setting (camera shape, chat style,
                    // two cameras, the scene) is already in it. R62: the `overlay` slot is for whatever sits on the preview.
                    ProgramPreviewView(feed: coordinator.programPreview.feed) {
                        // R57.2: the first camera sends nothing (a phone that is open but silent): the calm card, never black.
                        if coordinator.firstCameraSilent, previewCamera == .live {
                            GeometryReader { geo in
                                PreviewCardFace(title: NSFullUserName().split(separator: " ").first.map(String.init) ?? "You",
                                                note: CameraPictureRules.previewCardNote(cameraName: coordinator.firstStageCameraName), size: geo.size)
                            }
                            .transition(.opacity)
                        }
                        // R61.5: in Record mode the pieces are arranged right here, on the recording's own picture.
                        if coordinator.sessionMode.takesTheRecordPath {
                            let stage = coordinator.sessionMode == .stage   // stage-mode S17: the Stage's layout, not Record's
                            PreviewArranger(items: stage ? coordinator.stageArrangeItems() : recordArrangeItems,
                                            onChange: { id, rect in
                                                if stage { coordinator.setStagePiece(id: id, rect: rect) }
                                                else { RecordPiece(rawValue: id).map { coordinator.setRecordPiece($0, rect: rect) } }
                                            },
                                            onCommit: { id, rect in
                                                if stage { coordinator.setStagePiece(id: id, rect: rect) }
                                                else { RecordPiece(rawValue: id).map { coordinator.setRecordPiece($0, rect: rect) } }
                                            },
                                            onOpen: { openTilePanel($0) })
                        } else if let scene = meetingArrangeScene {
                            // R61.8: Meeting mode edits the scene on air the same way; saved when the drag ends (the library's
                            // change reaches the recording through the director, R65.2), the outline drawn live meanwhile.
                            PreviewArranger(items: meetingArrangeItems, onChange: { _, _ in },
                                            onCommit: { id, rect in
                                                coordinator.replaceShotLibrary(MeetingArrangeRules.library(coordinator.shotLibrary, afterMoving: id, to: rect, in: scene),
                                                               named: "Move in Meeting", undoManager: undoManager)
                                            },
                                            onOpen: { openTilePanel($0) })
                        }
                    }
                } else {
                    PreviewBoardView(board: meetingBoard, camera: modeFeeds.camera, screen: modeFeeds.screen,
                                     onOpen: { openTilePanel($0) })
                }
            } else if showLive, previewStalled {
                HStack(spacing: 8) {
                    Text("The preview didn\u{2019}t start")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Button("Try again") { retryPreview() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Brand.text)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.black.opacity(0.55), in: Capsule())
                .colorScheme(.dark)
            } else if showLive {
                ProgressView().controlSize(.small).colorScheme(.dark)
                    .padding(10)
                    .background(.black.opacity(0.55), in: Capsule())
            }
        }
        // A safety net: waiting 3s with no picture restarts the preview once;
        // 3s more and the card says so instead of spinning for ever.
        .task(id: showLive) {
            previewStalled = false
            guard showLive else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, showLive, !liveFrameReady else { return }
            coordinator.revivePreviewIfStalled(evenIfRunning: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, showLive, !liveFrameReady else { return }
            previewStalled = true
        }
        .onChange(of: liveFrameReady) { _, ready in if ready { previewStalled = false } }
        // Shape-preview R10: the screen can come back while the camera does not (back from another
        // desktop). Every 3 s while the card is live, an empty camera restarts the picture, once per
        // stall: after a restart it waits 10 s before trying again, so a dead camera never loops.
        .task(id: showLive) {
            guard showLive else { return }
            while !Task.isCancelled, showLive {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled, showLive, liveFrameReady else { continue }
                if coordinator.repairPreviewCameraIfStalled() {
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 1))
        .overlay(alignment: .bottomLeading) {
            if previewShown, !showLive, let problem = cameraProblem {
                HStack(spacing: 6) {
                    Text(problem.text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                    if let fixer = problem.fix {
                        Button("Open Settings") { fix(fixer) }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Brand.text)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.black.opacity(0.45), in: Capsule())
                .colorScheme(.dark)
                .padding(10)
            }
        }
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: liveFrameReady)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(showLive ? "Live preview. \(PreviewModeRules.summary(shownMode, modeInputs, startingSceneName: coordinator.recordingStart.name, meetingSeesProgram: ShareDeliveryRules.meetingSeesProgram(coordinator.shareDeliveryState)))" : "Picture people will see: \(lookText)")
    }

    /// What the card says in words, for VoiceOver and the tooltip.
    var lookText: String {
        LookSummary.shareText(coordinator.shareTarget)
    }

    /// A quiet glass capsule in the Ready row that grows the window to the
    /// right for the picture, and folds it away again.
    var previewButton: some View {
        Button { previewShown.toggle() } label: {
            Label(previewShown ? "Hide preview" : "Preview",
                  systemImage: previewShown ? "rectangle.lefthalf.inset.filled" : "rectangle.righthalf.inset.filled")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: Self.readyRowHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .greenroomGlass(in: Capsule(), interactive: true)
        .fixedSize()
        .help(previewShown ? "Hide the picture and turn the camera off"
                           : "Show the picture people will see. This turns the camera on.")
        .accessibilityLabel(previewShown ? "Hide preview" : "Preview")
        .accessibilityHint(previewShown ? "Narrows the window, hides the picture and turns the camera off"
                                        : "Widens the window and turns the camera on to show the picture people will see")
    }

    /// The open card starts the same live preview Settings -> Layouts and the
    /// Record view use (`startShapePreview`): on Home appearing with the card
    /// open, or on pressing Preview. A camera that cannot start shows its
    /// reason in the card instead.
    func startLive() {
        #if DEBUG
        if Self.debugSkipLive { return }
        #endif
        guard !showLive, !isLive, cameraProblem == nil else { return }
        showLive = true
        coordinator.startShapePreview(for: .home(previewID))
    }

    /// The card says live only when it is: every 2 seconds, an open card on
    /// Home with nothing live starts its picture if it is off, and claims it
    /// again if something else let go of it (owner, 2026-11-16: after a
    /// meeting ended the card stayed on the drawing).
    func keepPreviewHonest() {
        syncModeFeeds()
        guard HomePreviewRules.shouldRun(homeShown: coordinator.mainPage.isHome, previewShown: previewShown,
                                         sessionRunning: coordinator.isRunning, windowSeen: windowSeen),
              !isLive, !coordinator.isStopping else { return }
        if !showLive {
            startLive()
        } else if !coordinator.isShowingPreview(for: .home(previewID)) {
            coordinator.startShapePreview(for: .home(previewID))
        }
    }

    /// Try again on a stalled card: restart the picture and wait once more.
    func retryPreview() {
        previewStalled = false
        coordinator.revivePreviewIfStalled(evenIfRunning: true)
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if showLive, !liveFrameReady { previewStalled = true }
        }
    }

    #if DEBUG
    /// The tour expands the card without turning the owner's camera on.
    static var debugSkipLive = false
    #endif

    /// Why the picture cannot be live, in words; nil when it can.
    var cameraProblem: (text: String, fix: Fix?)? {
        if cameraAccess == .denied || cameraAccess == .restricted {
            return ("Camera unavailable: access is turned off", .cameraPrivacy)
        }
        if noCameraDevice { return ("Camera unavailable: no camera found", nil) }
        return nil
    }

    /// Off when Home goes away or a start begins. Only if this view turned it
    /// on: Settings -> Layouts shares the one preview and holds its own claim on it.
    func stopLive() {
        guard showLive else { return }
        showLive = false
        modeFeeds.stop()
        coordinator.setHomePreview(visible: false, picture: .board)
        coordinator.stopShapePreview(for: .home(previewID))
    }


    // MARK: Mic bar (R27)

    var micBarFace: MicBarRules.Face {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        let permission: MicBarRules.Permission = status == .authorized ? .granted : status == .notDetermined ? .notAsked : .denied
        let hasDevice = !microphones.isEmpty || AVCaptureDevice.default(for: .audio) != nil
        // No mute exists before Start: the in-meeting mute is Zoom's.
        return MicBarRules.face(hasDevice: hasDevice, muted: false, permission: permission,
                                metersThisDevice: coordinator.micDeviceUID.isEmpty)
    }

    var micBarName: String {
        LookSummary.microphoneText(uid: coordinator.micDeviceUID, microphones: microphones,
                                   system: AVCaptureDevice.default(for: .audio)?.localizedName)
    }

    /// Listens to the microphone only while the bar needs it (`MicBarRules.shouldListen`); never during a meeting.
    /// R117: whether the bar listens, from all its inputs; watched as one value.
    var micBarShouldListen: Bool {
        MicBarRules.shouldListen(homeShown: coordinator.mainPage.isHome, windowSeen: windowSeen,
                                 sessionRunning: coordinator.isRunning, face: micBarFace)
    }

    func syncMicBar() {
        if micBarShouldListen {
            if !barListening { barListening = true }
            if meter == nil { meter = MicLevelMonitor() }
            meter?.start()
        } else if barListening {
            barListening = false
            if !coordinator.stageLive { meter?.stop() }
        }
    }

    func startMeter() {
        if meter == nil { meter = MicLevelMonitor() }
        meter?.start()
    }

    /// Whether the meeting (or, before one, the library) arranges windows: false reads "Off" with a slashed
    /// icon (R26.1).
}
