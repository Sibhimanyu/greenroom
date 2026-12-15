#!/bin/bash
# The Stage console (stage-mode S10) off screen: the real StageConsoleView with SAMPLE data (flat colour stand-ins for the program and
# the slides, made-up names and questions, never a real frame). 1280x800 and 1000x640, a quiet state, a fuller one (a question on
# the screen, End armed), and the compact/roomy edges. Nothing is launched and no window is shown: an off-screen window only, no focus.
# Usage: scripts/render/stage-console.sh [outdir]   (default $TMPDIR/greenroom-render/stage-console)
NAME=stage-console; source "$(dirname "$0")/lib.sh"
stage_layouts   # the meeting bar's cells (BarIconButton, EndConfirmStrip, ...) and everything they pull in; sets LAYOUT_FILES, writes Brand.swift
# The Screen pop-out (pulled in by LAYOUT_FILES) embeds these two panels; the console draws neither.
printf 'import SwiftUI\nstruct PresentationPanel: View { var body: some View { Color.clear } }\nstruct QuestionsPanel: View { var body: some View { Color.clear } }\n' > "$STAGE/PanelStubs.swift"
# Pieces cut out of their real files (the files themselves carry coordinators): the scene card, the meeting's level meter, the copy button,
# (the switch row and Collapsible come with LAYOUT_FILES).
{ echo 'import SwiftUI'; sed -n '/^struct SceneSchematic/,/^}/p' App/UI/StudioPage.swift
  echo 'extension EnvironmentValues { var recordingCameraShape: RecordingCameraShape { get { self[ShapeKey.self] } set { self[ShapeKey.self] = newValue } } }'
  echo 'private struct ShapeKey: EnvironmentKey { static let defaultValue: RecordingCameraShape = .rounded }'; } > "$STAGE/Scene.swift"
{ echo 'import AppKit'; sed -n '/^final class LevelMeterView/,/^}/p' App/UI/MeetingWindow/MeetingMeters.swift; } > "$STAGE/Meter.swift"
{ echo 'import SwiftUI'; sed -n '/^struct CopyButton/,/^}/p' App/UI/MeetingSheetKit.swift; } > "$STAGE/Copy.swift"
render stage-console-render stage-console-main.swift $LAYOUT_FILES "$STAGE/PanelStubs.swift" "$STAGE/Scene.swift" "$STAGE/Meter.swift" "$STAGE/Copy.swift" \
  App/UI/StageConsole/StageConsoleView.swift App/UI/StageConsole/StageConsoleRules.swift App/UI/StageConsole/StageSessionRules.swift App/Questions/QuestionRow.swift App/Questions/QuestionsRules.swift App/Presentation/PresentationRules.swift \
  App/UI/ProgramPreviewView.swift App/UI/PreviewModeViews.swift App/UI/PreviewModeRules.swift App/UI/PreviewFrameRules.swift \
  App/UI/MicBarRules.swift \
  App/Stage/RecordLayoutRules.swift App/Stage/RecordArrangementRules.swift App/Stage/ShotDesign.swift App/Stage/ShotStandard.swift App/Layout/UnitRect.swift \
  App/Stage/CameraShapeRules.swift App/UI/PictureLookRules.swift
finish
