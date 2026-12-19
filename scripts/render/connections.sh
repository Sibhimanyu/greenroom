#!/bin/bash
# Settings -> Connections and the setup guide's Sign in / Connect steps, off screen, sample data (made-up names, a made-up
# channel, no keys), light and dark (docs/specs/connections-ux.md). Shows: the Settings toolbar tabs, the Connections tab
# with each connector page (Zoom: connected, own app set / unset, signed out, Coming soon; YouTube: 0, 1 and 3 channels,
# signed out; WorkDrive: connected, not connected, signed out), a connection question, and the guide's Sign in and Connect
# steps. The coordinator-fed tabs are cut out; the pages (ZoomPageContent, YouTubePageContent, WorkDriveContent), the shell,
# header and guide steps are what render.
# Usage: scripts/render/connections.sh [outdir]   (default $TMPDIR/greenroom-render/connections)
NAME=connections; source "$(dirname "$0")/lib.sh"
write_brand
cut_out() { # cut_out <file> <first line's text> <text of the line after the last> -> stdout without that range
  local s e; s=$(grep -n "^$2" "$1" | head -1 | cut -d: -f1); e=$(grep -n "^$3" "$1" | head -1 | cut -d: -f1)
  [ -n "$s" ] && [ -n "$e" ] || { echo "render: $1 markers moved: '$2' / '$3'" >&2; exit 1; }
  sed "${s},$((e-1))d" "$1"
}
cut_out App/UI/ZoomSettingsTab.swift '// MARK: - The tab' '// MARK: - The page' > "$STAGE/ZoomSettingsTab.swift"
cut_out App/UI/YouTubeSettingsTab.swift '// MARK: - The tab' '// MARK: - The page' > "$STAGE/YouTubeSettingsTab.swift"
# Only the pieces the sheet and the page share (the sheet itself is coordinator- and ButtonReasons-bound).
{ echo "import SwiftUI"; echo "import AppKit"; awk '/^\/\/ MARK: - Shared pieces/{p=1} p{print}' App/UI/YouTubeUploadSheet.swift; } > "$STAGE/YouTubeUploadSheet.swift"
grep -q "MadeForKidsChoice" "$STAGE/YouTubeUploadSheet.swift" || { echo "render: YouTubeUploadSheet shared pieces moved" >&2; exit 1; }
awk '/^extension ZoomSignInSection \{/{skip=1} skip&&/^}/{skip=0; next} !skip' App/UI/ZoomSignInSection.swift > "$STAGE/ZoomSignInSection.swift"
awk '/^struct (ZoomSignInCheckRow|ZoomSetupCheckRow): View \{/{skip=1} skip&&/^}/{skip=0; next} !skip' App/UI/ZoomCheckPanel.swift > "$STAGE/ZoomCheckPanel.swift"
cat > "$STAGE/CheckRowStub.swift" <<'SWIFT'
import SwiftUI
struct ZoomSignInCheckRow: View {
    var lines: [ZoomCheckLine] = []
    var body: some View { ZoomCheckButtonRow(title: ZoomRouteCheck.signIn.title, lines: lines, isRunning: false, onCheck: {}, onView: {}) }
}
struct ZoomSetupCheckRow: View {
    var lines: [ZoomCheckLine] = []
    var body: some View { ZoomCheckButtonRow(title: ZoomRouteCheck.setup.title, lines: lines, isRunning: false, onCheck: {}, onView: {}) }
}
// The cloud setting is Share's (coordinator-free but heavy); a same-looking stand-in.
struct CloudAutoSaveToggle: View {
    @State var on = false
    var body: some View {
        Toggle("Save new sessions to the cloud automatically", isOn: $on)
        Text("When a session ends it is uploaded to your own WorkDrive. Only you can see it until you share it. Off by default.")
            .font(.callout).foregroundStyle(.secondary)
    }
}
SWIFT
printf 'enum SessionNotes { static let enabledKey = "sessionNotesEnabled" }\nenum CoordinatorController { static let copyInviteOnStartKey = "copyInviteOnStart" }\n' > "$STAGE/Stub.swift"
{ echo "import SwiftUI"; awk '/^struct AdvancedDisclosure/{p=1} p{print} p&&/^}/{exit}' App/UI/ZoomSignInSection.swift; } > "$STAGE/AdvancedDisclosure.swift"
{ echo "import Foundation"
  awk '/^\/\/\/ The upload sheet.s starting values/{p=1} /^\/\/\/ An upload that did not go through/{exit} p{print}' App/YouTube/CoordinatorController+YouTube.swift
} > "$STAGE/YouTubeTypes.swift"
# The Settings tab list alone (MorePanelRules), without the rest of Home's panel rules.
{ echo "import Foundation"; awk '/^enum MorePanelRules \{/{p=1} p{print} p&&/^}/{exit}' App/UI/HomeTilePanelRules.swift; } > "$STAGE/MorePanelRules.swift"
grep -q "enum MorePanelRules" "$STAGE/MorePanelRules.swift" || { echo "render: MorePanelRules moved" >&2; exit 1; }
# The "faded, with a reason" modifier is AppKit-popover bound: a stand-in that fades the same way.
printf 'import SwiftUI\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.opacity(reason == nil ? 1 : 0.45).help(reason ?? "") } }\n' > "$STAGE/UnavailableStub.swift"
# AdvancedDisclosure is in ZoomSignInSection (kept whole above); drop the duplicate copy.
rm -f "$STAGE/AdvancedDisclosure.swift"
render connections-render connections-main.swift "$STAGE/ZoomSettingsTab.swift" "$STAGE/YouTubeSettingsTab.swift" "$STAGE/YouTubeUploadSheet.swift" \
  "$STAGE/ZoomSignInSection.swift" "$STAGE/YouTubeTypes.swift" "$STAGE/Brand.swift" "$STAGE/Stub.swift" "$STAGE/UnavailableStub.swift" "$STAGE/MorePanelRules.swift" \
  App/UI/SettingsKit.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift App/UI/Tiles.swift App/UI/TileAppearance.swift App/UI/Glass.swift \
  App/UI/YouTubeAccountViews.swift App/YouTube/YouTubeAccountChoiceRules.swift App/YouTube/YouTubeChannelRules.swift \
  App/YouTube/YouTubeOAuth.swift App/YouTube/YouTubeRouteRules.swift App/YouTube/YouTubeUploadRules.swift App/YouTube/YouTubeErrorRules.swift \
  App/Zoom/ZoomScopes.swift App/Zoom/ZoomMarketplaceGuide.swift App/Zoom/ZoomMarketplacePages.swift App/Zoom/ZoomStartOverRules.swift App/UI/ZoomStartOverButton.swift \
  App/Zoom/ZoomUserAuthRules.swift App/Zoom/ZoomRouteRules.swift App/Zoom/ZoomRouteChoiceRules.swift App/Zoom/ZoomSignInAvailability.swift App/Zoom/ZoomGuideFlowRules.swift App/Zoom/ZoomSetupFlow.swift App/Zoom/ZoomPageSnapshot.swift App/Zoom/ZoomPage.swift App/Zoom/ZoomSetupCheckRules.swift App/Zoom/ZoomCheckActionRules.swift \
  "$STAGE/ZoomCheckPanel.swift" "$STAGE/CheckRowStub.swift" \
  App/Account/ConnectionsRules.swift App/UI/ConnectionsPieces.swift App/UI/ConnectGuideSteps.swift
finish
