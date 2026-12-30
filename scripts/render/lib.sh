#!/bin/bash
# Shared by scripts/render/*.sh. Off-screen renders: each script compiles the real
# App/ view sources (plus small stand-ins for coordinator- or AppKit-bound pieces)
# with one of swift/*-main.swift into a throwaway tool, which draws sample data into
# off-screen windows and writes PNGs. No app launch, no focus taken, App/ never edited.
#
#   NAME       set by the caller; default output is $TMPDIR/greenroom-render/$NAME
#   $1         output folder (optional)
#   RENDER_REF a git ref: render the committed App/ at that ref instead of the working
#              tree (immune to someone's half-done edits), e.g. RENDER_REF=HEAD
set -euo pipefail

RENDER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$RENDER_DIR/../.." && pwd)"
TMP="${TMPDIR:-/tmp}"; TMP="${TMP%/}"
OUT="${1:-$TMP/greenroom-render/$NAME}"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
STAGE="$TMP/greenroom-render-stage/$NAME"
rm -rf "$STAGE"; mkdir -p "$STAGE"; touch "$STAGE/.start"

cd "$ROOT"
if [ -n "${RENDER_REF:-}" ]; then
  mkdir -p "$STAGE/src"
  git archive "$RENDER_REF" App scripts/render/swift | tar -x -C "$STAGE/src"
  cd "$STAGE/src"
fi

# Renders that load a staged synthetic take (editor-p2 to p6) need $MEDIA (take/, slide-N.png, Calm piano.m4a; never real footage;
# kept outside git under .context/editor-design/media). Without it they exit 77, which all.sh reports as SKIP, not FAIL.
need_media() {
  [ -f "$MEDIA/take/Reading class.mp4" ] && return 0
  echo "SKIP: no staged media in $MEDIA (set MEDIA=<folder with take/, slide-N.png, Calm piano.m4a>)" >&2
  exit 77
}

# Brand without the asset catalog: the colorset's accent (#5FA83C) as a literal.
write_brand() {
  { echo "import SwiftUI"
    awk '/^enum Brand \{/{p=1} p{print} p&&/^}/{exit}' App/GreenroomApp.swift \
      | sed 's|Color("AccentColor")|Color(nsColor: NSColor(srgbRed: 0x5F/255, green: 0xA8/255, blue: 0x3C/255, alpha: 1))|'
  } > "$STAGE/Brand.swift"
}

# Settings -> Layouts and everything it pulls in. The tab struct (coordinator-bound)
# is cut out; LayoutPageContent is what renders. Sets LAYOUT_FILES.
stage_layouts() {
  write_brand
  local start end
  start=$(grep -n '^// MARK: - The tab' App/UI/LayoutSettingsTab.swift | cut -d: -f1)
  end=$(grep -n '^// MARK: - Icons' App/UI/LayoutSettingsTab.swift | cut -d: -f1)
  sed "${start},$((end-1))d" App/UI/LayoutSettingsTab.swift > "$STAGE/LayoutSettingsTab.swift"
  # The meeting bar's pop-up menu is an AppKit bridge; a clear stand-in keeps the bar's layout.
  printf 'import SwiftUI\nstruct MenuPopUpOverlay: View { let label: String; let entries: () -> [MenuEntry]; var body: some View { Color.clear } }\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self } }\n' > "$STAGE/PopStub.swift"
  LAYOUT_FILES="$STAGE/LayoutSettingsTab.swift $STAGE/Brand.swift $STAGE/PopStub.swift
    $(ls App/UI/Layout*.swift | grep -v 'SettingsTab\|ChoiceMenu' | tr '\n' ' ')
    App/Layout/UnitRect.swift App/Layout/LayoutTemplate.swift App/Layout/LayoutBuiltIns.swift App/Layout/LayoutGeometry.swift App/Layout/DisplayAssignment.swift App/Layout/LayoutCamera.swift
    App/Layout/WorkspaceSwitchRules.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift App/Stage/ShotDesign.swift App/Stage/ShotStandard.swift App/Layout/LayoutEditorRules.swift App/Layout/LayoutEditHistory.swift App/Layout/LayoutDisplayCrossing.swift App/Layout/Visibility.swift App/Layout/ShareOpening.swift App/Layout/LayoutPlacementRules.swift
    App/Layout/DisplayResolver.swift App/Layout/AppCatalog.swift App/Layout/AppPickerCatalog.swift App/Layout/AppPickerRules.swift App/UI/AppPickerPopover.swift App/Layout/RoomScreenRules.swift App/Layout/WindowListRules.swift
    App/UI/VisibilitySymbols.swift App/Stage/CameraPictureRules.swift App/ButtonReasons.swift App/Presentation/PresentationRules.swift App/Settings/MeetingMode.swift App/Stage/Camera2Rules.swift App/Stage/CameraModeRules.swift App/Stage/CameraSourceRules.swift App/Stage/RecordArrangementRules.swift App/Stage/RecordingPhase.swift App/Stage/Room.swift App/Stage/ShareSurfaceRules.swift App/Stage/ShotTileRules.swift App/StateAuditRules.swift App/UI/PresentMenuSpec.swift App/WifiCam/WifiCamWire.swift  App/Stage/RecordModeRules.swift App/Stage/StudioPageRules.swift App/Stage/PhoneCameraRules.swift App/UI/VisibilityIcon.swift App/UI/MeetingTheme.swift
    App/UI/CardStrip.swift App/UI/SettingsKit.swift App/UI/PreviewFrameRules.swift
    App/UI/Segmented.swift App/UI/GreenroomPopover.swift App/UI/Tiles.swift App/UI/Fields.swift App/UI/TileAppearance.swift
    App/UI/Glass.swift App/UI/PopoverPlacement.swift App/UI/SegmentedMath.swift
    App/UI/CameraLookControls.swift App/UI/SharePopout.swift App/Stage/ShareDeliveryRules.swift App/Stage/SessionMode.swift
    App/UI/MuteHintRules.swift App/UI/MenuPanelPlacement.swift App/UI/MeetingToolbarLayout.swift App/Layout/MeetingSetup.swift App/Layout/MeetingSetupStore.swift App/Layout/MeetingSetupLine.swift App/UI/HomeTilePanels.swift App/UI/HomeTilePanelRules.swift App/UI/HomeCalmRules.swift App/UI/DockHint.swift
    App/UI/MeetingBarContent.swift App/UI/HandCountBadge.swift App/Zoom/HandNoticeRules.swift App/UI/EndConfirmStrip.swift App/UI/MeetingBarModel.swift App/UI/MeetingMenuSpec.swift App/UI/StopVideoRules.swift
    App/ShareVisibilityRules.swift App/MeetingCollapseRules.swift App/ShortcutStore.swift App/ShortcutModel.swift App/KeyCombo.swift App/LiveExitRules.swift
    App/Stage/CameraState.swift App/Stage/WebcamShape.swift App/Stage/ShareTargetModel.swift App/Stage/PresenceGeometry.swift
    App/Stage/CameraEffects.swift App/Stage/CameraBackgroundChoice.swift App/UI/Rooms/RoomsSurface.swift App/Stage/StageLayout.swift App/Stage/MainPersonSelector.swift App/Stage/StageFrame.swift
    App/Zoom/MeetingShareRules.swift App/Stage/RecordTileRules.swift"
}

# What HomeTilePanelRules (MicPanelRules, SetupSummary, ...) needs; for renders that compile MeetingMenuSpec without the panels.
HOME_RULES_FILES="App/UI/HomeTilePanelRules.swift App/UI/HomeCalmRules.swift App/Stage/WebcamShape.swift App/Layout/LayoutCamera.swift
  App/Stage/PresenceGeometry.swift App/Stage/ShareTargetModel.swift App/Layout/UnitRect.swift"

# The Home pop-outs (HomeTilePanels) and the shared pieces they use. Sets PANEL_FILES.
stage_panels() {
  write_brand
  PANEL_FILES="$STAGE/Brand.swift App/UI/HomeTilePanels.swift App/UI/HomeTilePanelRules.swift App/UI/HomeCalmRules.swift
    App/UI/Tiles.swift App/UI/TileAppearance.swift App/UI/SettingsKit.swift App/UI/VisibilitySymbols.swift App/UI/VisibilityIcon.swift
    App/UI/MeetingTheme.swift App/Stage/CameraState.swift App/UI/Glass.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift
    App/Stage/WebcamShape.swift App/Layout/LayoutCamera.swift App/Stage/PresenceGeometry.swift App/Stage/ShareTargetModel.swift App/Layout/UnitRect.swift"
}

# Adds $1 to render's `added`, unless it is compiled already or has a screen or an engine in it. The rest: the list.
_also() {
  local def="$1"; shift
  [ -n "$def" ] || return 0
  case " $* " in *" $def "*) return 0;; esac
  case " ${added[*]-} " in *" $def "*) return 0;; esac
  local pure='^import (Foundation|CoreGraphics|CoreImage|CoreImage\.CIFilterBuiltins|CoreVideo|ImageIO|Vision|Combine|Security|CryptoKit)$'
  if [ -z "$(grep -E '^import ' "$def" | grep -vE "$pure")" ]; then added+=("$def"); fi
}

# render <tool-name> <main.swift under swift/> <sources...>: compile, then run into $OUT.
# A compile failure stops the script (never runs a stale tool).
render() {
  local tool="$STAGE/$1" log="$STAGE/$1.log" main="$2"; shift 2
  # Top-level code compiles only in a file named main.swift.
  cp "$RENDER_DIR/swift/$main" "$STAGE/main.swift"
  # A source listed twice (two helpers that both pull it in) is compiled once: swiftc refuses duplicates.
  local uniq=() seen=" " f
  for f in "$@"; do case "$seen" in *" $f "*) ;; *) uniq+=("$f"); seen="$seen$f ";; esac; done
  set -- "${uniq[@]}"
  # Files without a screen or an engine (their imports are all in `pure` below) that a source names but the script
  # did not list are pulled in by symbol and the compile retried, so a file split off later does not break every
  # render: the file that declares a missing type, and every file that extends a type with a missing member.
  # Anything heavier (SwiftUI, AppKit, coordinators) still needs a listing or a stub in the script. The one stand-in
  # made here is the engine's log line, which the rooms' window register calls.
  local tries=0
  # The list as one module, on six threads: file by file and one at a time a big list took 7 minutes.
  while ! swiftc -wmo -num-threads 6 ${RENDER_OPT:--Onone} -suppress-warnings -module-name Render "$@" "$STAGE/main.swift" -o "$tool" >"$log" 2>&1; do
    local added=() sym def defs
    for sym in $(grep -oE "cannot find (type )?'[A-Za-z0-9_]+'" "$log" | sed "s/.*'\(.*\)'/\1/" | sort -u); do
      def=$(grep -rlE "^(@MainActor )?(public |final |private |fileprivate )*(enum|struct|class|protocol|actor|typealias) $sym\b" App 2>/dev/null | head -1 || true)
      if [ "$sym" = CoordinatorController ]; then
        def="$STAGE/EngineStub.swift"
        printf '@MainActor enum CoordinatorController { static func sessionLog(_ line: String) {} }\n' > "$def"
      fi
      _also "$def" "$@"
    done
    # "type 'X' has no member", "value of type 'X' has no member": X's extensions in files of their own.
    for sym in $({ grep -oE "type '[A-Za-z0-9_]+' has no member" "$log" || true; } | sed "s/type '\(.*\)' has.*/\1/" | sort -u); do
      defs=$(grep -rlE "^(@MainActor )?extension $sym\b" App 2>/dev/null || true)
      for def in $defs; do _also "$def" "$@"; done
    done
    # A bare name no type declares (a member an extension elsewhere gives its own type): the file with that extension.
    if [ ${#added[@]} -eq 0 ]; then
      for sym in $({ grep -oE "cannot find '[a-z][A-Za-z0-9_]*' in scope" "$log" || true; } | sed "s/.*find '\(.*\)' in.*/\1/" | sort -u); do
        for def in $(grep -rlE "^ +(static )?(func|var|let) $sym\b" App 2>/dev/null || true); do
          grep -qE '^(@MainActor )?extension ' "$def" && _also "$def" "$@"
        done
      done
    fi
    tries=$((tries+1))
    if [ ${#added[@]} -eq 0 ] || [ $tries -gt 40 ]; then
      grep -E "error" "$log" | sort -u | head -30 || true   # a killed compiler leaves no line
      echo "render: compiling $main failed (full log: $log)" >&2
      exit 1
    fi
    echo "render: also compiling ${added[*]}" >&2
    set -- "$@" "${added[@]}"
  done
  # RENDER_NO_RUN=1: compile only (a type-check of the real sources); nothing is run, no window is made.
  [ -n "${RENDER_NO_RUN:-}" ] && { echo "render: $1 compiled (not run)"; return 0; }
  "$tool" "$OUT" || { local s=$?; echo "render: $main stopped with exit $s while drawing" >&2; exit "$s"; }
}

finish() {
  [ -n "${RENDER_NO_RUN:-}" ] && return 0
  local n; n=$(find "$OUT" -maxdepth 1 -name '*.png' -newer "$STAGE/.start" | wc -l | tr -d ' ')
  echo "$NAME: $n PNGs written to $OUT"
  [ "$n" -gt 0 ] || { echo "render: no PNGs written" >&2; exit 1; }
}

# The Program director's pure decision files (SessionMode, ProgramDirector, RecordArrangementRules, ShareEndRules): Foundation only.
PROGRAM_RULES_FILES="App/Stage/SessionMode.swift App/Stage/ProgramDirector.swift App/Stage/RecordArrangementRules.swift App/StateAuditRules.swift App/Stage/CameraPictureRules.swift"
