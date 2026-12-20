#!/bin/bash
# Crew invites on the Mac (.context/plans/crew-invites.md), off screen, sample data, light and dark: the invite sheet (empty, with invites,
# mail not set up, signed out), the plan sheet (new, saved), the Start offer (one plan, several), and the console's Invite row
# (mac-invite-*, mac-plan-*, mac-start-*, mac-console-invite-*), and the Upcoming card, group and menu bar line (mac-upcoming-*).
# Usage: scripts/render/crew-invites.sh [outdir]   (default .context/invites)
NAME=crew-invites; source "$(dirname "$0")/lib.sh"
[ -n "${1:-}" ] || OUT="$(mkdir -p "$ROOT/../../../.context/invites" 2>/dev/null; cd "$ROOT/../../../.context/invites" && pwd)"
write_brand
printf 'import SwiftUI\nextension View { func unavailable(because reason: String?, shortcut: KeyboardShortcut? = nil) -> some View { self.opacity(reason == nil ? 1 : 0.45).help(reason ?? "") } }\n' > "$STAGE/Stubs.swift"
render crew-invites-render crew-invites-main.swift "$STAGE/Brand.swift" "$STAGE/Stubs.swift" \
  App/UI/StageConsole/CrewInviteViews.swift App/CoHost/CrewInviteRules.swift App/CoHost/PlanCountdown.swift App/UI/CrewUpcomingViews.swift App/UI/Fields.swift
finish
