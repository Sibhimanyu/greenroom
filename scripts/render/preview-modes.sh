#!/bin/bash
# Home's live preview modes (spec studio-recording R25), off screen with SAMPLE pictures only (drawn
# gradients, never a real camera frame or screen): Meeting and Recording in the main states, the header
# switch in light and dark and at a narrow width. Usage: scripts/render/preview-modes.sh [outdir]
NAME=preview-modes; source "$(dirname "$0")/lib.sh"
write_brand
# The backdrop token lives beside the Layouts picture (a heavy file); a stand-in carries the same value.
printf 'import SwiftUI\nstruct LayoutEveryonePicture { static let backdrop = Color(red: 16.0/255, green: 24.0/255, blue: 40.0/255) }\n' > "$STAGE/BackdropStub.swift"
render preview-modes-render preview-modes-main.swift "$STAGE/Brand.swift" "$STAGE/BackdropStub.swift" \
  App/UI/PreviewModeViews.swift App/UI/PreviewModeRules.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift \
  App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift App/Layout/UnitRect.swift App/Stage/OverlayRules.swift App/Stage/OverlayDrawing.swift App/Stage/OverlayDemoRules.swift App/Stage/StudioStartRules.swift
finish
