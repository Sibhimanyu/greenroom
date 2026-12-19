#!/bin/bash
# The Share modal (empty, with people, uploading, shared, not connected, signed out), the Save-to-cloud setup modal, the chooser
# cards (before, uploading, saved) and the confirmations, off screen, sample data, light and dark (spec workdrive-sharing.md W120+).
# Real sources: ShareModalViews, ShareModalRules, CloudRules. Usage: scripts/render/share-modal.sh [outdir]   (default /tmp/share-shots)
NAME=share-modal; source "$(dirname "$0")/lib.sh"
[ -n "${1:-}" ] || OUT="$(mkdir -p /tmp/share-shots && cd /tmp/share-shots && pwd)"
write_brand
printf 'import SwiftUI\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.opacity(reason == nil ? 1 : 0.45).help(reason ?? "") } }\n' > "$STAGE/UnavailableStub.swift"
# Only SessionThumbnail (cut as it is) and a one-case SessionKind: the rest of SessionsContent needs the editor.
{ echo 'import SwiftUI'; echo 'import AppKit'; echo 'enum SessionKind { case recording; var symbol: String { "play.rectangle" } }'; awk '/^struct SessionThumbnail/{p=1} p{print} p&&/^}/{exit}' App/UI/SessionsContent.swift; } > "$STAGE/SessionsContentCut.swift"
{ echo 'import Foundation'; awk '/^enum VersionTime/{p=1} /^enum VersionID/{p=1} p{print} p&&/^}/{p=0}' App/Recording/TakeVersionRules.swift; } > "$STAGE/VersionIDs.swift"
render share-modal-render share-modal-main.swift "$STAGE/Brand.swift" "$STAGE/UnavailableStub.swift" "$STAGE/SessionsContentCut.swift" "$STAGE/VersionIDs.swift" \
  App/Share/ShareModalViews.swift App/Share/ShareModalRules.swift App/Share/CloudRules.swift App/Share/ShareStateRules.swift App/Share/ShareManifestRules.swift \
  App/Share/ShareProblem.swift App/Share/CarrierRules.swift App/Share/DirectEditRules.swift App/Share/ZohoRules.swift
finish
