#!/bin/bash
# Editing a meeting take's boxes off screen (studio-recording R148.10, R148.11): builds a small SYNTHETIC meeting take (flat
# drawn figures and a drawn slide, made-up names; never real footage), loads it in the real EditorViewModel, moves the active
# speaker's box, shows someone else in it, hides and leaves out, and lays out the real EditorPage with a box selected. The
# picture is a frame of the real export of that edit. The Show menu is a macOS menu, which a bitmap cannot hold, so its
# choices are drawn beside its control.
# Usage: scripts/render/meeting-edit.sh [outdir]   (default $TMPDIR/greenroom-render/meeting-edit)
NAME=meeting-edit; source "$(dirname "$0")/lib.sh"
write_brand
printf 'import SwiftUI\nenum Collapse { static var animation: Animation? { nil } }\n' > "$STAGE/CollapseStub.swift"
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import SwiftUI
// Sharing is left out: the editor only asks it whether this take belongs to a session, and here it never does.
extension Notification.Name { static let librarySessionsChanged = Notification.Name("render.library"); static let sharedSessionsChanged = Notification.Name("render.shared")
  static let renderFinished = Notification.Name("render.finished"); static let takeVersionSaved = Notification.Name("render.version") }
struct ShareRequest { var folder: URL; var title: String; var lengthSeconds: Double }
struct RenderCarrier { func sections(sessionID: String) async throws -> [SectionRules.Section]? { nil }
  func sectionsCall(sessionID: String, edit: SectionRules.Edit) async throws {} }
final class ShareController { static let shared = ShareController(); let carrier = RenderCarrier()
  var sectionToTick: String?; var pendingRequest: ShareRequest?
  func sessionID(forFolder: String) -> String? { nil }
  func renderOffer(forFolder: String) -> (title: String, id: String)? { nil } }
final class AccountStore { static let shared = AccountStore(); var isSignedIn: Bool { false } }
enum CoordinatorController { static func sessionLog(_ line: String) {} }
enum SessionFolders { static var recordingsDirectory: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["RENDER_ROOT"] ?? "/tmp/gr-render-recs") } }
/// The real session.json shape for what the editor reads (names, the edit link); the render writes one.
struct SessionMetadata: Codable { var title: String?; var kind: String?; var names: [String: String]?; var editedFrom: EditSource?; var takes: [LiveTruthRules.TakeRef]?
  static func load(in folder: URL) -> SessionMetadata {
    (try? JSONDecoder().decode(SessionMetadata.self, from: Data(contentsOf: folder.appendingPathComponent("session.json")))) ?? SessionMetadata() }
  func name(for file: URL) -> String? { names?[file.lastPathComponent] }
  func save(in folder: URL) { try? JSONEncoder().encode(self).write(to: folder.appendingPathComponent("session.json")) } }
// The app's job list, people field and layout drawings are stood in for: none of them shows on the page rendered here.
extension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self } }
struct ArrangeItem: Identifiable, Equatable { var id: String; var title: String; var rect: UnitRect; var isOnTop: Bool }
struct SceneSchematic: View { let design: ShotDesign; var body: some View { Color.clear } }
struct PeopleField: View { @Binding var text: String; var placeholder: String; var label: String; var size: CGFloat; var radius: CGFloat
  var onSubmit: () -> Void = {}; var body: some View { TextField(placeholder, text: $text) } }
final class JobCenter { static let shared = JobCenter()
  struct Controls { var cancel: (() -> Void)?; var pause: (() -> Void)?; var resume: (() -> Void)?; var retry: (() -> Void)?; var start: (() -> Void)? }
  func isActive(_ id: String) -> Bool { false }
  func add(_ item: JobItem, controls: Controls) {}
  func update(_ id: String, progress: Double) {}
  func finish(_ id: String, outputPath: String) {}
  func remove(_ id: String) {}
  func fail(_ id: String, reason: String) {} }
private struct RenderShapeKey: EnvironmentKey { static let defaultValue = RecordingCameraShape.rounded }
extension EnvironmentValues { var recordingCameraShape: RecordingCameraShape { get { self[RenderShapeKey.self] } set { self[RenderShapeKey.self] = newValue } } }
struct PersonAvatar: View { var name: String? = nil; var email: String; var zuid: String? = nil; var size: CGFloat = 26; var letters: String? = nil
  var body: some View { Circle().fill(Color.secondary.opacity(0.3)).frame(width: size, height: size) } }
struct RenderPresentation { var recording: URL?; var presenter: String; var presentedAt: Date }
enum ScreenroomLibrary { static func presentations() -> [RenderPresentation] {
  [RenderPresentation(recording: URL(fileURLWithPath: "/tmp/gr-render-recs/Book club/Book club.mp4"), presenter: "Book club, Monday",
                      presentedAt: Date(timeIntervalSinceNow: -86_400)),
   RenderPresentation(recording: URL(fileURLWithPath: "/tmp/gr-render-recs/Staff meeting/Staff meeting.mp4"), presenter: "Staff meeting",
                      presentedAt: Date(timeIntervalSinceNow: -4 * 86_400))] } }
enum RailCardStyle {
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }
    static var fill: Color { Color.primary.opacity(0.05) }
}
struct EditBlockDivider: View {
    let height: CGFloat; let width: CGFloat; let range: ClosedRange<CGFloat>
    var onSet: (CGFloat) -> Void; var onReset: () -> Void
    var body: some View {
        Capsule().fill(Color.primary.opacity(0.2)).frame(width: 36, height: 3).frame(width: width, height: 10)
    }
}
SWIFT
DEPS="App/Layout/WindowListRules.swift App/Layout/LayoutBuiltIns.swift App/Stage/ProgramLayoutSnapshot+Shot.swift App/Jobs/JobRules.swift App/Recording/StageEncoderRules.swift App/Recording/LayerRules.swift App/Recording/LayerTimeline.swift App/Stage/StageFrame.swift App/Stage/StageLayout.swift App/Stage/WebcamShape.swift App/Stage/PresenceGeometry.swift App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift App/Stage/StageRenderer.swift App/Stage/GreenScreenKey.swift App/Recording/VoiceRules.swift App/Stage/CameraState.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Recording/SessionThumbnails.swift App/Recording/SessionClips.swift App/Recording/SessionClipExporter.swift App/UI/TakesAndClipsRules.swift App/UI/SessionTakesList.swift App/UI/GreenroomPopover.swift App/UI/PopoverPlacement.swift App/UI/Glass.swift App/UI/VisibilitySymbols.swift App/UI/SessionDetailRules.swift App/UI/Fields.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift App/Stage/ShotBoxRules.swift App/Recording/TakeFolderRules.swift App/Recording/TakeEditDocument.swift App/Stage/PictureFitRules.swift App/Recording/ExtraMicRules.swift App/Recording/TakeLayerManifest.swift App/Recording/ProgramLayoutTimeline.swift App/UI/Rooms/Store/RoomShownReactions.swift App/Recording/OverlayBurnIn.swift App/Recording/SessionTimelineRules.swift App/Recording/ChatLogRules.swift App/Stage/GreenScreenRules.swift App/Stage/StageFrames.swift App/Stage/CameraPicture.swift App/Stage/ShotDrawing.swift App/Stage/OverlayDrawing.swift App/Stage/ChatPictures.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift App/Stage/ShotStandard.swift App/Layout/UnitRect.swift App/Stage/I420Conversion.swift App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift App/Stage/CameraShapeDrawing.swift App/Stage/StudioStartRules.swift App/Stage/StudioPageRules.swift App/Stage/CameraPictureDrawing.swift App/Stage/CameraPictureRules.swift App/Stage/SessionMode.swift App/Stage/CameraModeRules.swift App/Stage/CameraDirectorSettings.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/Stage/PhoneCameraRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift App/Recording/QuestionLog.swift App/Stage/PictureKit.swift App/Recording/TakeFiles.swift App/Recording/QuestionTrack.swift App/Recording/FinishedVideo.swift App/Recording/TakeVersionStore.swift App/UI/Tiles.swift App/Stage/PeopleFrame.swift App/Recording/RecordingSafety.swift App/Recording/MicRules.swift App/Stage/PictureLook.swift App/CoHost/LiveTruthRules.swift App/Presentation/SectionRules.swift App/Recording/TakeVersionRules.swift App/Recording/TakeFolder.swift App/Stage/StageLayoutRules.swift App/UI/TileAppearance.swift App/Presentation/SectionStore.swift App/Share/ShareProblem.swift App/Stage/ShotOutlineRules.swift App/Recording/StayAwake.swift App/SessionPhase.swift App/Share/DirectEditRules.swift App/Recording/SoundGuards.swift App/Recording/FinishedVideoRules.swift App/Stage/EveryoneSeats.swift App/Stage/Room.swift App/Stage/ShotTileRules.swift App/Stage/RecordArrangementRules.swift App/CoHost/LedgerRules.swift App/Stage/RecordCameraRules.swift App/Stage/RecordLayoutRules.swift App/Share/ShareScopeRules.swift App/Share/ZohoRules.swift App/Recording/StayAwakeRules.swift App/ButtonReasons.swift App/Share/CarrierRules.swift App/Share/ShareConnectRules.swift App/Share/ShareManifestRules.swift App/Stage/RecordModeRules.swift App/Stage/RecordTileRules.swift App/Share/ShareStateRules.swift App/Layout/LayoutGeometry.swift App/Layout/LayoutTemplate.swift App/Settings/MeetingMode.swift App/Share/CloudLifecycleRules.swift App/Share/CloudRules.swift App/Share/ShareModalRules.swift App/Layout/DisplayAssignment.swift App/Layout/RoomScreenRules.swift App/Layout/MeetingSetup.swift App/Stage/ShareTargetModel.swift App/UI/LayoutRefineRules.swift App/Account/AccountRules.swift App/Account/LibrarySyncRules.swift App/Account/SessionLibraryRules.swift App/Stage/ShareSurfaceRules.swift App/Layout/Visibility.swift App/UI/HomeCalmRules.swift App/UI/HomeTilePanelRules.swift App/Layout/ShareOpening.swift App/MeetingCollapseRules.swift App/ShareVisibilityRules.swift App/Layout/LayoutPlacementRules.swift"
# Liquid Glass does not draw into a bitmap, which would leave the box's floating bar with no ground: the copy compiled
# here takes the material path that older macOS takes.
sed 's/#available(macOS 26, \*)/#available(macOS 99, *)/' App/UI/Glass.swift > "$STAGE/Glass.swift"
DEPS="${DEPS/App\/UI\/Glass.swift/$STAGE/Glass.swift}"
render meeting-edit-render meeting-edit-main.swift "$STAGE/Brand.swift" "$STAGE/Stubs.swift" "$STAGE/CollapseStub.swift" App/Editor/*.swift $DEPS
finish
