#!/bin/bash
# The Export sheet with and without "Send the render to the session" (docs/specs/workdrive-sharing.md W169), off screen, sample
# values only, light and dark. Real sources: ExportOptionsContent (cut out of EditorView.swift, which needs the coordinator),
# SaveSheetRules, DirectEditRules, EditorButtonStyle, GreenroomSegmented.
# Usage: scripts/render/export-send.sh [outdir]   (default $TMPDIR/greenroom-render/export-send)
NAME=export-send; source "$(dirname "$0")/lib.sh"
write_brand
{ echo 'import SwiftUI'; echo 'import AVFoundation'; awk '/^enum ExportQuality/{p=1} /^enum ExportFormat/{p=1} p{print} p&&/^}/{p=0}' App/Editor/VideoExporter.swift; } > "$STAGE/ExportKinds.swift"
{ echo 'import SwiftUI'; awk '/^\/\/\/ The Save sheet from plain values/{p=1} p{print} p&&/^}/{exit}' App/Editor/EditorView.swift; } > "$STAGE/ExportContentCut.swift"
{ echo 'import Foundation'; awk '/^enum VersionTime/{p=1} /^enum VersionID/{p=1} p{print} p&&/^}/{p=0}' App/Recording/TakeVersionRules.swift; } > "$STAGE/VersionIDs.swift"
render export-send-render export-send-main.swift "$STAGE/Brand.swift" "$STAGE/VersionIDs.swift" "$STAGE/ExportKinds.swift" "$STAGE/ExportContentCut.swift" \
  App/Editor/SaveSheetRules.swift App/Editor/EditorTheme.swift App/UI/Fields.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift \
  App/Share/DirectEditRules.swift App/Share/CarrierRules.swift App/Share/ShareProblem.swift App/Share/ShareManifestRules.swift App/Share/ZohoRules.swift App/Share/CloudRules.swift App/Share/ShareStateRules.swift App/Share/CloudLifecycleRules.swift
finish
