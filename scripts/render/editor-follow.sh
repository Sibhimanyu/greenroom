#!/bin/bash
# Follow person (docs/specs/editor-layers.md R20 to R27) off screen: the inspector's switch in each state (off, choosing, analysing, on,
# lost part of the time, cannot, light and dark) and a cropped frame: a synthetic camera picture (a speaker and a person on a projected
# slide behind them, drawn shapes, no real footage), the people found with the slide figure left out, and the crop the rules give, cut
# by the real FollowCropDrawing. Usage: scripts/render/editor-follow.sh [outdir]   (default .context/editor-follow)
NAME=editor-follow
source "$(dirname "$0")/lib.sh"
if [ -z "${1:-}" ]; then OUT="$ROOT/.context/editor-follow"; mkdir -p "$OUT"; fi
write_brand
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import SwiftUI
struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { EditorPanelHeader(title: title); content() }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
extension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.disabled(reason != nil) } }
SWIFT
render editor-follow-render editor-follow-main.swift "$STAGE/Brand.swift" "$STAGE/Stubs.swift" \
  App/Editor/FollowPanel.swift App/Editor/FollowRules.swift App/Editor/FollowCropDrawing.swift App/Editor/EditorTheme.swift
finish
