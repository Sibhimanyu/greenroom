#!/bin/bash
# The Stage console page (stage-mode S10) off screen: the real StageConsoleSidebar, Content and Bar with SAMPLE data (flat colour stand-ins for the program and
# the slides, made-up names and questions, never a real frame). 1512x945 light and dark: a take rolling, nothing recording, End asked.
# Nothing is launched and no window is shown: an off-screen window only, no focus.
# Usage: scripts/render/stage-console.sh [outdir]   (default $TMPDIR/greenroom-render/stage-console)
NAME=${NAME:-stage-console}; source "$(dirname "$0")/lib.sh"
stage_layouts   # the meeting bar's cells (BarIconButton, EndConfirmStrip, ...) and everything they pull in; sets LAYOUT_FILES, writes Brand.swift
# The real Unavailable.swift is compiled below, so the stub's copy of `unavailable` would be ambiguous.
grep -v 'func unavailable(because' "$STAGE/PopStub.swift" > "$STAGE/PopStub.tmp" && mv "$STAGE/PopStub.tmp" "$STAGE/PopStub.swift"
# The Screen pop-out (pulled in by LAYOUT_FILES) embeds these two panels; the console draws neither.
printf 'import SwiftUI\nstruct CrewInviteSection: View { var presenters = false; var body: some View { Color.clear } }\n' > "$STAGE/CrewStub.swift"
printf 'import SwiftUI\nstruct PresentationPanel: View { var body: some View { Color.clear } }\nstruct QuestionsPanel: View { var body: some View { Color.clear } }\nfinal class PresentationFeed { static let shared = PresentationFeed(); var projectorLine: String? { nil }; var quietNote: String? { nil } }\n' > "$STAGE/PanelStubs.swift"
# Pieces cut out of their real files (the files themselves carry coordinators): the scene card, the meeting's level meter, the copy button,
# (the switch row and Collapsible come with LAYOUT_FILES).
{ echo 'import SwiftUI'; sed -n '/^struct SceneSchematic/,/^}/p' App/UI/StudioPage.swift
  echo 'extension EnvironmentValues { var recordingCameraShape: RecordingCameraShape { get { self[ShapeKey.self] } set { self[ShapeKey.self] = newValue } } }'
  echo 'private struct ShapeKey: EnvironmentKey { static let defaultValue: RecordingCameraShape = .rounded }'; } > "$STAGE/Scene.swift"
{ echo 'import SwiftUI'; sed -n '/^final class PresenterVideoMonitor/,/^}/p' App/Presentation/PresenterPeer.swift; } > "$STAGE/Monitor.swift"
{ echo 'import AppKit'; sed -n '/^final class LevelMeterView/,/^}/p' App/UI/MeetingWindow/MeetingMeters.swift; } > "$STAGE/Meter.swift"
{ echo 'import SwiftUI'; sed -n '/^struct CopyButton/,/^}/p' App/UI/MeetingSheetKit.swift; } > "$STAGE/Copy.swift"
render stage-console-render stage-console-main.swift $LAYOUT_FILES "$STAGE/PanelStubs.swift" "$STAGE/CrewStub.swift" App/UI/StageConsole/SectionStartView.swift "$STAGE/Scene.swift" "$STAGE/Meter.swift" "$STAGE/Copy.swift" "$STAGE/Monitor.swift" \
  App/UI/StageConsole/StageConsoleView.swift App/UI/StageConsole/TeamCodeJoinSheet.swift App/UI/ScanToJoinSheet.swift App/UI/ScanToJoinRules.swift App/Stage/OwnSlideRules.swift App/UI/Unavailable.swift App/UI/UnavailableNote.swift App/Stage/CameraPictureRules.swift App/WifiCam/WifiDeviceRules.swift App/Settings/MeetingMode.swift App/WifiCam/PhoneMicRules.swift App/Stage/RecordCameraRules.swift App/Layout/RoomDisplayNote.swift App/UI/PresentMenuSpec.swift App/StateAuditRules.swift App/Stage/ShotTileRules.swift App/Stage/ShotOutlineRules.swift App/Stage/ShareSurfaceRules.swift App/Stage/Room.swift App/Stage/RecordingPhase.swift App/Stage/PictureLook.swift App/Stage/CameraSourceRules.swift App/Stage/CameraModeRules.swift App/Presentation/StillRules.swift App/Presentation/StageRTCRules.swift App/CoHost/CoHostRules.swift App/ButtonReasons.swift App/Presentation/PresenterVideoRules.swift App/Stage/ProjectorPacing.swift App/Presentation/CardOwnerRules.swift App/Stage/PictureFitRules.swift App/UI/PreviewBoxTargetRules.swift App/Stage/StudioPageRules.swift App/Stage/RecordModeRules.swift App/WifiCam/QRCodeImage.swift App/UI/StageConsole/StageConsoleRules.swift App/Presentation/HopRules.swift App/Presentation/HotSwitchRules.swift App/Presentation/RoomScreenChoice.swift App/Presentation/ProjectorStateRules.swift App/UI/StageConsole/PresenterCardRules.swift App/UI/ConsoleField.swift App/Recording/NotesRules.swift App/Screenroom/NoteByline.swift App/Screenroom/ScreenroomNote.swift App/CoHost/CrewRules.swift App/UI/StageConsole/CrewMessagesRules.swift App/UI/StageConsole/CrewMessagesView.swift App/Stage/RecordingPhase.swift App/Presentation/StillRules.swift App/Presentation/PresenterVideoRules.swift App/UI/StageConsole/StageSessionRules.swift App/Questions/QuestionRow.swift App/Questions/QuestionsRules.swift App/Questions/QuestionsCardRules.swift App/UI/StageConsole/QuestionsCardView.swift App/Recording/QuestionLogRules.swift App/Recording/QuestionLog.swift App/Recording/TakeFiles.swift App/Presentation/PresentationRules.swift \
  App/UI/PreviewArranger.swift App/UI/PreviewArrangerRules.swift App/UI/Glass.swift App/UI/ProgramPreviewView.swift App/UI/Rooms/Kit/RoomsLiveSurface.swift App/UI/PreviewModeViews.swift App/UI/PreviewModeRules.swift App/UI/PreviewFrameRules.swift \
  App/UI/MicBarRules.swift App/Stage/Camera2Rules.swift App/Stage/PhoneCameraRules.swift App/WifiCam/WifiCamWire.swift \
  App/Stage/RecordLayoutRules.swift App/Stage/RecordArrangementRules.swift App/Stage/ShotDesign.swift App/Stage/ShotStandard.swift App/Layout/UnitRect.swift \
  App/Stage/CameraShapeRules.swift App/UI/PictureLookRules.swift
finish
