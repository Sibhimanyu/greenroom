#!/bin/bash
# The editor's P4 surfaces off screen (docs/specs/editor-redesign.md R55 to R66): the page with the Screen and Camera lanes
# holding a hide-camera block, a blur on the screen, a shape and a background; the inspector for a picked stretch (the layer
# actions, one off with its reason); for a selected camera edit and a selected blur; and the no-layers and unusable-layers
# explanations. Light and dark. The real EditorViewModel loads the same synthetic 48-minute take as editor-p2.sh; its layer
# state is staged with EditorLayers.stageForRender (no layer files). The picture is a staged stand-in (plate, camera, blur).
# Usage: scripts/render/editor-p4.sh [outdir]   MEDIA=<folder with take/, slide-N.png, Calm piano.m4a>
#   (default MEDIA: .context/editor-design/media)
NAME=editor-p4; source "$(dirname "$0")/lib.sh"
export MEDIA="${MEDIA:-$ROOT/.context/editor-design/media}"
need_media
write_brand
printf 'import SwiftUI\nenum Collapse { static var animation: Animation? { nil } }\n' > "$STAGE/CollapseStub.swift"
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import SwiftUI
enum SessionFolders { static var recordingsDirectory: URL { FileManager.default.temporaryDirectory.appendingPathComponent("gr-render-recs") } }
struct SessionMetadata { var title: String?; var kind: String?; var names: [String: String]?; var editedFrom: EditSource?
  static func load(in: URL) -> SessionMetadata { SessionMetadata() }
  func name(for: URL) -> String? { nil }
  func save(in: URL) {} }
struct RenderPresentation { var recording: URL?; var presenter: String; var presentedAt: Date }
enum ScreenroomLibrary { static func presentations() -> [RenderPresentation] { [] } }
enum RailCardStyle {
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }
    static var fill: Color { Color.primary.opacity(0.05) }
}
/// The page's divider handle (the real one is in SessionDetailContent.swift, which needs the coordinator).
struct EditBlockDivider: View {
    let height: CGFloat; let width: CGFloat; let range: ClosedRange<CGFloat>
    var onSet: (CGFloat) -> Void; var onReset: () -> Void
    var body: some View {
        Capsule().fill(Color.primary.opacity(0.2)).frame(width: 36, height: 3).frame(width: width, height: 10)
    }
}
SWIFT
DEPS="App/Recording/StageEncoderRules.swift App/Recording/LayerRules.swift App/Recording/LayerTimeline.swift
 App/Stage/StageFrame.swift App/Stage/StageLayout.swift App/Stage/WebcamShape.swift App/Stage/PresenceGeometry.swift
 App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift App/Stage/StageRenderer.swift App/Stage/GreenScreenKey.swift App/Stage/AudioOnlyCard.swift App/Recording/VoiceRules.swift
 App/Stage/CameraState.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Recording/SessionThumbnails.swift
 App/Recording/SessionClips.swift App/Recording/SessionClipExporter.swift
 App/UI/TakesAndClipsRules.swift App/UI/GreenroomPopover.swift App/UI/PopoverPlacement.swift
 App/UI/Glass.swift App/UI/VisibilitySymbols.swift App/UI/SessionDetailRules.swift App/UI/Fields.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift"
render editor-p4-render editor-p4-main.swift "$STAGE/Brand.swift" "$STAGE/Stubs.swift" "$STAGE/CollapseStub.swift" App/Editor/*.swift $DEPS
finish
