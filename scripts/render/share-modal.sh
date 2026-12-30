#!/bin/bash
# The Share modal (empty, with people, uploading, shared, not connected, signed out), the Save-to-cloud setup modal, the chooser
# cards (before, uploading, saved) and the confirmations, off screen, sample data, light and dark (spec workdrive-sharing.md W120+).
# Real sources: ShareModalViews, ShareModalRules, CloudRules. Usage: scripts/render/share-modal.sh [outdir]   (default /tmp/share-shots)
NAME=share-modal; source "$(dirname "$0")/lib.sh"
[ -n "${1:-}" ] || OUT="$(mkdir -p /tmp/share-shots && cd /tmp/share-shots && pwd)"
write_brand
printf 'import SwiftUI\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.opacity(reason == nil ? 1 : 0.45).help(reason ?? "") } }\n' > "$STAGE/UnavailableStub.swift"
# The people field's avatars without their photos: the photo store signs in to a web page.
printf 'import AppKit\nimport Combine\nfinal class ProfilePhotoStore: ObservableObject { static let shared = ProfilePhotoStore(); var version = 0; var hasSession = false; func image(for email: String) -> NSImage? { nil }; func request(email: String, zuid: String?) {} }\n' > "$STAGE/ProfilePhotoStub.swift"
# The people field's types without the client that calls the service.
awk '/^final class DirectoryClient/{exit} {print}' App/Account/DirectoryClient.swift | sed '$d' > "$STAGE/DirectoryCut.swift"
# Only SessionThumbnail (cut as it is) and a one-case SessionKind: the rest of SessionsContent needs the editor.
{ echo 'import SwiftUI'; echo 'import AppKit'; echo 'enum SessionKind { case recording; var symbol: String { "play.rectangle" } }'; awk '/^struct SessionThumbnail/{p=1} p{print} p&&/^}/{exit}' App/UI/SessionsContent.swift; } > "$STAGE/SessionsContentCut.swift"
{ echo 'import Foundation'; awk '/^enum VersionTime/{p=1} /^enum VersionID/{p=1} p{print} p&&/^}/{p=0}' App/Recording/TakeVersionRules.swift; } > "$STAGE/VersionIDs.swift"
render share-modal-render share-modal-main.swift "$STAGE/Brand.swift" "$STAGE/UnavailableStub.swift" "$STAGE/ProfilePhotoStub.swift" "$STAGE/SessionsContentCut.swift" "$STAGE/VersionIDs.swift" "$STAGE/DirectoryCut.swift" \
  App/Share/ShareModalViews.swift App/Share/ShareModalRules.swift App/Share/CloudRules.swift App/Share/ShareStateRules.swift App/Share/ShareManifestRules.swift \
  App/Share/ShareProblem.swift App/Share/CarrierRules.swift App/Share/DirectEditRules.swift App/Share/ZohoRules.swift \
  App/Share/ShareScopeViews.swift App/UI/PersonAvatar.swift App/UI/PeopleField.swift App/Account/PhotoRules.swift App/Recording/RecordingSafety.swift App/Layout/WindowListRules.swift App/Layout/LayoutBuiltIns.swift App/Layout/LayoutTemplate.swift \
  App/Share/ShareConnectRules.swift App/Presentation/SectionRules.swift App/Share/ShareScopeRules.swift App/UI/PeopleFieldRules.swift \
  App/Share/CloudLifecycleRules.swift App/Account/LibrarySyncRules.swift App/Account/SessionLibraryRules.swift App/Editor/TimeMapRules.swift \
  App/Editor/TimelineLaneRules.swift App/Layout/UnitRect.swift App/Layout/MeetingSetup.swift App/UI/LayoutRefineRules.swift \
  App/Stage/ShareTargetModel.swift App/Stage/CameraState.swift App/Layout/RoomScreenRules.swift App/CoHost/CrewInviteRules.swift \
  App/Account/AccountRules.swift App/Editor/EditSequence.swift App/CoHost/LiveTruthRules.swift App/Editor/SectionLaneRules.swift \
  App/Editor/VoiceTracksRules.swift App/UI/HomeTilePanelRules.swift App/UI/HomeCalmRules.swift App/Layout/Visibility.swift \
  App/Stage/ShareSurfaceRules.swift App/Layout/LayoutGeometry.swift App/Questions/QuestionsRules.swift App/CoHost/LedgerRules.swift \
  App/Recording/VoiceRules.swift App/Stage/SessionMode.swift App/UI/VisibilitySymbols.swift App/Layout/ShareOpening.swift \
  App/ShareVisibilityRules.swift App/MeetingCollapseRules.swift App/Layout/DisplayAssignment.swift App/Presentation/HopRules.swift \
  App/Recording/QuestionLogRules.swift App/Presentation/StageRTCRules.swift App/Recording/SoundGuards.swift App/Recording/TakeFiles.swift \
  App/Layout/LayoutPlacementRules.swift App/Recording/QuestionLog.swift App/Presentation/CardOwnerRules.swift App/Presentation/StillRules.swift \
  App/Presentation/HotSwitchRules.swift App/Presentation/PresenterVideoRules.swift App/Stage/ProjectorPacing.swift App/Presentation/RoomScreenChoice.swift \
  App/Presentation/StageCropRules.swift App/Presentation/ProjectorStateRules.swift App/UI/StageConsole/StageConsoleRules.swift App/Stage/CameraSourceRules.swift \
  App/WifiCam/PhoneMicRules.swift App/Presentation/PresentationRules.swift App/Stage/RecordCameraRules.swift App/Layout/RoomDisplayNote.swift \
  App/Stage/CameraModeRules.swift App/WifiCam/WifiDeviceRules.swift \
  App/Stage/CameraPictureRules.swift App/Stage/PhoneCameraRules.swift App/Stage/Camera2Rules.swift App/WifiCam/WifiCamWire.swift \
  App/Stage/ShotStandard.swift App/AppIdentity.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift \
  App/Stage/EveryoneSeats.swift App/Stage/Room.swift App/Stage/ShotTileRules.swift App/Stage/OverlayRules.swift \
  App/Stage/CameraShapeRules.swift App/Stage/RecordModeRules.swift App/Stage/StudioPageRules.swift App/Stage/RecordArrangementRules.swift
finish
