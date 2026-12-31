#!/bin/bash
# The editor's P6 surfaces off screen (docs/specs/editor-redesign.md R77 to R90): a staged session of three takes joined on one
# timeline (Take 2 has no layers or voices: hatched "No layers" and empty voice lanes, a "Meeting sound" stretch), the join
# chips on the Clips row, the take switcher open under the title, the "Add a take..." list, a joined take's page ("In this
# edit"), a marked clip's page, "Mark as a clip" on a picked stretch, and the Watch page's list with an edited version after
# its take. Light and dark. The real EditorViewModel loads the synthetic 48-minute take of editor-p2.sh; Take 2 and Take 3
# are made here from the staged slides with ffmpeg (no real recording). The first take's layer state is staged with
# EditorLayers.stageForRender. The toolbar is a stand-in strip; the popovers are drawn in place.
# Usage: scripts/render/editor-p6.sh [outdir]   MEDIA=<folder with take/, slide-N.png> (default .context/editor-design/media)
NAME=editor-p6; source "$(dirname "$0")/lib.sh"
export MEDIA="${MEDIA:-$ROOT/.context/editor-design/media}"
need_media
export P6_STAGE="$STAGE/media"
mkdir -p "$P6_STAGE"
# Two short synthetic takes from the staged slides, with silent sound (a joined take needs an audio track).
ffmpeg -loglevel error -y -loop 1 -framerate 2 -i "$MEDIA/slide-3.png" -f lavfi -i anullsrc=r=48000:cl=mono -t 372 \
  -vf scale=640:-2 -r 2 -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest "$P6_STAGE/Take 2.mp4"
ffmpeg -loglevel error -y -loop 1 -framerate 2 -i "$MEDIA/slide-6.png" -f lavfi -i anullsrc=r=48000:cl=mono -t 65 \
  -vf scale=640:-2 -r 2 -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest "$P6_STAGE/Take 3.mp4"
write_brand
printf 'import SwiftUI\nenum Collapse { static var animation: Animation? { nil } }\n' > "$STAGE/CollapseStub.swift"
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import SwiftUI
enum SessionFolders { static var recordingsDirectory: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["P6_ROOT"] ?? "/tmp/gr-render-recs") } }
/// The real session.json shape for what the editor reads (names, the edit link); the render writes one.
struct SessionMetadata: Codable { var title: String?; var kind: String?; var names: [String: String]?; var editedFrom: EditSource?
  static func load(in folder: URL) -> SessionMetadata {
    (try? JSONDecoder().decode(SessionMetadata.self, from: Data(contentsOf: folder.appendingPathComponent("session.json")))) ?? SessionMetadata() }
  func name(for file: URL) -> String? { names?[file.lastPathComponent] }
  func save(in folder: URL) { try? JSONEncoder().encode(self).write(to: folder.appendingPathComponent("session.json")) } }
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
DEPS="App/Recording/StageEncoderRules.swift App/Recording/LayerRules.swift App/Recording/LayerTimeline.swift
 App/Stage/StageFrame.swift App/Stage/StageLayout.swift App/Stage/WebcamShape.swift App/Stage/PresenceGeometry.swift
 App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift App/Stage/StageRenderer.swift App/Stage/GreenScreenKey.swift App/Stage/AudioOnlyCard.swift App/Recording/VoiceRules.swift
 App/Stage/CameraState.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Recording/SessionThumbnails.swift
 App/Recording/SessionClips.swift App/Recording/SessionClipExporter.swift
 App/UI/TakesAndClipsRules.swift App/UI/SessionTakesList.swift App/UI/GreenroomPopover.swift App/UI/PopoverPlacement.swift
 App/UI/Glass.swift App/UI/VisibilitySymbols.swift App/UI/SessionDetailRules.swift App/UI/Fields.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift"
render editor-p6-render editor-p6-main.swift "$STAGE/Brand.swift" "$STAGE/Stubs.swift" "$STAGE/CollapseStub.swift" App/Editor/*.swift $DEPS
finish
