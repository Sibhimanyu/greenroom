#!/bin/bash
# Sections (docs/specs/sections.md), off screen, sample data, light and dark: the Stage console's New section card and its popover
# (mac-console-section-*), the editor's Sections lane (mac-editor-sections-lane-*), the Share modal's per-person picker (mac-share-section-*).
# Usage: scripts/render/sections.sh [outdir]   (default .context/sections)
NAME=sections; source "$(dirname "$0")/lib.sh"
[ -n "${1:-}" ] || OUT="$(mkdir -p "$ROOT/../../../.context/sections" 2>/dev/null; cd "$ROOT/../../../.context/sections" && pwd)"
write_brand
printf 'import SwiftUI\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.opacity(reason == nil ? 1 : 0.45).help(reason ?? "") } }\nextension View { func greenroomPopover<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> C) -> some View { self } }\n' > "$STAGE/Stubs.swift"

# 1. The Stage console card.
render sections-console-render sections-console-main.swift "$STAGE/Brand.swift" "$STAGE/Stubs.swift" \
  App/UI/StageConsole/SectionStartView.swift App/Presentation/SectionRules.swift

# 2. The editor's lane (the real TimelineLanesView, as editor-p1 builds it).
{ echo "import Foundation"; sed -n '/^\/\/\/ A diamond on the Camera lane/,$p' App/Editor/EditorViewerDirect.swift; } > "$STAGE/CameraMark.swift"
{ echo "import Foundation"; sed -n '/^struct QuestionLogEvent/,/^}/p' App/Recording/QuestionLog.swift; } > "$STAGE/QuestionEvent.swift"
render sections-lane-render sections-lane-main.swift "$STAGE/Brand.swift" \
  App/Editor/TimelineLanesView.swift App/Editor/TimelineLaneRules.swift App/Editor/SectionLaneRules.swift App/Presentation/SectionRules.swift App/Editor/EditorVoicesView.swift \
  App/Editor/EditorVoices.swift App/Editor/VoiceTracksRules.swift App/Recording/ExtraMicRules.swift App/Recording/VoiceRules.swift \
  App/Editor/EditorTheme.swift App/UI/SessionDetailRules.swift App/Editor/InspectorRules.swift App/Editor/TakeJoinRules.swift App/Editor/LayerEditUIRules.swift "$STAGE/CameraMark.swift" App/Editor/LayerEdits.swift App/Editor/SceneBox.swift App/Editor/SceneBoxEdits.swift App/Editor/SceneBoxWords.swift App/Stage/CameraState.swift App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift App/Editor/ViewerDirectRules.swift App/Editor/LayerRecomposeRules.swift App/Editor/EditSequence.swift App/Recording/StageEncoderRules.swift App/Stage/StageLayout.swift App/Stage/StageRenderer.swift App/Stage/GreenScreenKey.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/PresenceGeometry.swift App/Stage/StageFrame.swift App/Stage/PictureKit.swift App/Editor/TakeComposeSource.swift App/Stage/CameraModeRules.swift App/Stage/PhoneCameraRules.swift App/Recording/SessionTimelineRules.swift App/Recording/ChatLogRules.swift App/Recording/TakeFolderRules.swift App/Recording/TakeFiles.swift App/Stage/ShotDesign.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Layout/UnitRect.swift App/Recording/ProgramLayoutTimeline.swift App/UI/Rooms/Store/RoomShownReactions.swift App/Recording/TakeEditDocument.swift App/Editor/TakeComposeRules.swift App/Editor/TakeEditRules.swift App/Recording/TakeLayerManifest.swift App/Editor/MeetingPictures.swift App/Recording/LayerTimeline.swift App/Recording/LayerRules.swift App/Stage/WebcamShape.swift App/UI/VisibilitySymbols.swift App/Editor/QuestionLaneRules.swift App/Recording/QuestionTrack.swift "$STAGE/QuestionEvent.swift" App/Recording/RecordingSafety.swift App/Stage/RecordCameraRules.swift App/Stage/RecordLayoutRules.swift  App/WifiCam/WifiDeviceRules.swift  App/Stage/RecordModeRules.swift  App/Stage/StudioPageRules.swift  App/Stage/StageLayoutRules.swift App/Stage/ShotOutlineRules.swift 

# 3. The Share modal's picker.
printf 'import SwiftUI\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.opacity(reason == nil ? 1 : 0.45).help(reason ?? "") } }\n' > "$STAGE/UnavailableStub.swift"
{ echo 'import SwiftUI'; echo 'import AppKit'; echo 'enum SessionKind { case recording; var symbol: String { "play.rectangle" } }'; awk '/^struct SessionThumbnail/{p=1} p{print} p&&/^}/{exit}' App/UI/SessionsContent.swift; } > "$STAGE/SessionsContentCut.swift"
{ echo 'import Foundation'; awk '/^enum VersionTime/{p=1} /^enum VersionID/{p=1} p{print} p&&/^}/{p=0}' App/Recording/TakeVersionRules.swift; } > "$STAGE/VersionIDs.swift"
render sections-share-render sections-share-main.swift "$STAGE/Brand.swift" "$STAGE/UnavailableStub.swift" "$STAGE/SessionsContentCut.swift" "$STAGE/VersionIDs.swift" \
  App/Share/ShareModalViews.swift App/Share/ShareModalRules.swift App/Share/ShareScopeViews.swift App/Share/ShareScopeRules.swift App/Presentation/SectionRules.swift \
  App/Editor/TimelineLaneRules.swift App/Editor/SectionLaneRules.swift App/Share/CloudRules.swift App/Share/ShareStateRules.swift App/Share/ShareManifestRules.swift \
  App/Share/ShareProblem.swift App/Share/CarrierRules.swift App/Share/DirectEditRules.swift App/Share/ZohoRules.swift \
  App/Recording/RecordingSafety.swift App/Recording/VoiceRules.swift App/Editor/VoiceTracksRules.swift App/Recording/ExtraMicRules.swift
finish
