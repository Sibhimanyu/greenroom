#!/bin/bash
# The Sessions library with the cloud, off screen, sample data only (docs/specs/workdrive-sharing.md W100 to W119):
# the sidebar's Library group, the rows with their cloud, shared and versions marks, the empty and signed-out states, and the
# Cloud card with its Versions list in four states. Real sources: SessionRow, SessionChips, CloudRules, CloudCardView, VersionsListView.
# The sidebar List is a copy of SessionsSidebar's sections (that file is coordinator-bound).
# Usage: scripts/render/sessions-cloud.sh [outdir]   (default $TMPDIR/greenroom-render/sessions-cloud)
NAME=sessions-cloud; source "$(dirname "$0")/lib.sh"
write_brand
printf 'import SwiftUI\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.opacity(reason == nil ? 1 : 0.45).help(reason ?? "") } }\n' > "$STAGE/UnavailableStub.swift"
# SessionsContent.swift without the window (SessionsLayout) and the inspector models: the thumbnail and the badges stay.
awk '/^\/\/ MARK: - The window/{skip=1} /^\/\/\/ One session: its picture, what it is/{skip=0} /^\/\/ MARK: - Inspector/{skip=1} !skip{print}' App/UI/SessionsContent.swift > "$STAGE/SessionsContentCut.swift"
# Only VersionID and VersionTime from the take-version rules (the rest needs the editor), cut out as they are.
{ echo 'import Foundation'; awk '/^enum VersionTime/{p=1} /^enum VersionID/{p=1} p{print} p&&/^}/{p=0}' App/Recording/TakeVersionRules.swift; } > "$STAGE/VersionIDs.swift"
render sessions-cloud-render sessions-cloud-main.swift "$STAGE/Brand.swift" "$STAGE/UnavailableStub.swift" "$STAGE/SessionsContentCut.swift" "$STAGE/VersionIDs.swift" \
  App/UI/SessionsRow.swift App/UI/SessionsQuery.swift App/Share/CloudRules.swift App/Share/CloudParts.swift App/Share/CarrierRules.swift App/Share/DirectEditRules.swift \
  App/Share/ShareProblem.swift App/Share/ShareManifestRules.swift App/Share/ShareStateRules.swift App/Share/ZohoRules.swift \
  App/UI/Tiles.swift App/UI/TileAppearance.swift App/UI/Glass.swift
finish
