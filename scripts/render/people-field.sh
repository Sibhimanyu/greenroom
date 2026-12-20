#!/bin/bash
# The email box with live suggestions (PeopleField), off screen, sample people, light and dark: the list open in the Share modal and in the
# Invite sheet (with chips), "Recent" on focus, the connect-WorkDrive row, an "Add <email>" row, and the Schedule sheet's Host field
# (mac-people-*). A preview model holds the list open; nothing is launched, no focus is taken.
# Usage: scripts/render/people-field.sh [outdir]   (default .context/people)
NAME=people-field; source "$(dirname "$0")/lib.sh"
[ -n "${1:-}" ] || OUT="$(mkdir -p "$ROOT/../../../.context/people" 2>/dev/null; cd "$ROOT/../../../.context/people" && pwd)"
write_brand
printf 'import SwiftUI\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.opacity(reason == nil ? 1 : 0.45).help(reason ?? "") } }\n' > "$STAGE/UnavailableStub.swift"
{ echo 'import SwiftUI'; echo 'import AppKit'; echo 'enum SessionKind { case recording; var symbol: String { "play.rectangle" } }'; awk '/^struct SessionThumbnail/{p=1} p{print} p&&/^}/{exit}' App/UI/SessionsContent.swift; } > "$STAGE/SessionsContentCut.swift"
{ echo 'import Foundation'; awk '/^enum VersionTime/{p=1} /^enum VersionID/{p=1} p{print} p&&/^}/{p=0}' App/Recording/TakeVersionRules.swift; } > "$STAGE/VersionIDs.swift"
render people-field-render people-field-main.swift "$STAGE/Brand.swift" "$STAGE/UnavailableStub.swift" "$STAGE/SessionsContentCut.swift" "$STAGE/VersionIDs.swift" \
  App/UI/PeopleField.swift App/UI/PeopleFieldRules.swift App/Account/DirectoryClient.swift App/UI/StageConsole/CrewInviteViews.swift App/CoHost/CrewInviteRules.swift \
  App/CoHost/PlanCountdown.swift App/UI/CrewUpcomingViews.swift App/UI/Fields.swift \
  App/Share/ShareModalViews.swift App/Share/ShareModalRules.swift App/Share/CloudRules.swift App/Share/ShareStateRules.swift App/Share/ShareManifestRules.swift \
  App/Share/ShareScopeViews.swift App/Recording/RecordingSafety.swift App/Share/ShareScopeRules.swift App/Presentation/SectionRules.swift App/Share/ShareProblem.swift App/Share/CarrierRules.swift App/Share/DirectEditRules.swift App/Share/ZohoRules.swift
finish
