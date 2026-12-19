# Connections: how Settings and the setup guide are laid out

Status: built 2026-12-19 (owner ask: "Since YouTube, WorkDrive and Zoom are becoming connectors, we have to change the setup guide UX, the app Settings UX and all accordingly"). Rendered off screen only (`scripts/render/connections.sh`); no real sign-in, Zoom, Google or WorkDrive was clicked through.
Builds on `connections.md` (the account holds the connections), `accounts.md`, `youtube-channels.md`, `workdrive-sharing.md`, `zoom-setup-flow.md`.

## The idea in one line
Zoom, YouTube and WorkDrive are **connectors**. Each has one page in Settings with the same skeleton, one step in the setup guide, and one set of words. The account only says whether the connectors follow you to other Macs.

## 1. Settings

### What the code gave us (so the plan differs a little from the brief)
Settings is a **toolbar-tab window** (`SettingsView`, a `TabView`), not a sidebar. So "Connections" is **one tab** that has its own list of connectors on the left; the page for the chosen connector is on the right. The separate **Zoom** and **YouTube** tabs are gone; their pages moved in as the Zoom and YouTube connector pages, so ⌘-number shortcuts shift by one for the tabs after them (there are now 8, with Account 9, still under ten).

Tab order: `Account` (Debug-only gate unchanged, `SettingsTabs.buildHasAccount`) · Workspaces · Devices · Recording · Shortcuts · **Connections** · Cues · Transfer. Home's More panel lists the same tabs (`MorePanelRules`).

### The Connections tab
Left: the connectors, each with a neutral icon, its name and a live status (dot + word). Under them, only while signed out **and** the build has an Account tab: "Sign in to Greenroom to keep these on every Mac." with a Sign in button. WorkDrive is listed only where the build has an Account tab (it is held by the account; without one there is no way to connect it from Settings. The Share sheet still connects it, W60).

Right: the connector page. Every page has the same skeleton:

| # | Section | Zoom | YouTube | WorkDrive |
|---|---|---|---|---|
| 1 | Header: icon, name, status word, who or what it is connected as, **one primary action** | status line of the chosen way; primary: *Set up your own Zoom app* / *Edit setup…* (opens the guide's Zoom step); a quiet line "Sign in with Zoom: coming soon, waiting for Zoom's review. Your own Zoom app works today." | "Connected as <channel>" / "3 channels connected" / "No channel connected"; no button here: the Add a channel / Sign in button is the first thing in section 2 | "Zoho WorkDrive · <data centre>" / "Not connected"; primary: *Connect WorkDrive* / *Disconnect* / Cancel; signed out: "Sign in to Greenroom first" |
| 2 | **Your own app** (how Greenroom connects) | the existing choice: Your own Zoom apps ⟷ Sign in with Zoom (Coming soon), the check, Start over… | "Your own app and channels": Greenroom's Google app ⟷ your own Google app, the channels list, Add a channel, Make default, Remove, Sign out of all | none (WorkDrive has no own app) |
| 3 | The service's behaviour | Meeting (display name), During the meeting | Recordings: After recording (Do nothing / Ask / Upload), Visibility, Made for kids | Cloud sessions: what it is for, Save new sessions to the cloud automatically, (Debug: Test WorkDrive) |

Conflicts ("This Mac and your Greenroom account have different details for your own Zoom app", two buttons) show at the top of the right side, whichever connector is open.

The Account tab keeps the sign-in and profile and now holds one line that points to Connections ("Open Connections"); the old Connections and WorkDrive sections left it.

### Deep links
`SettingsTabs.destination`: `"zoom"`, `"youtube"`, `"workdrive"`, `"connections"` all open the Connections tab; `ConnectionsRules.connector(forTabID:)` picks the page (`"connections"` = Zoom). Home's Zoom pill, the menu bar, the failure cards, the upload sheet all keep working through the existing ids.

## 2. States (one word each, in the list and in every header)

| Word | Meaning | Dot |
|---|---|---|
| Connected | It works on this Mac, and the account holds it (or the build has no account) | filled green |
| Set up needed | Nothing to use yet: connect it, or set up your own app. WorkDrive signed out also reads this ("Sign in to Greenroom first") | empty ring |
| Coming soon | The way in is not open yet. Used on the Zoom page for Greenroom's own Zoom sign-in (the segment badge and the header's quiet line); no connector as a whole is Coming soon | dashed ring |
| On this Mac only | It works here but nobody is signed in to Greenroom, so no other Mac has it | grey ring |

| Connector | Ready means | Signed in | Signed out (build with Account) | Build without Account |
|---|---|---|---|---|
| Zoom | the chosen way passes (`ZoomRouteChoice.tone == .good`) | Connected | On this Mac only | Connected |
| YouTube | at least one channel on the chosen Google app | Connected | On this Mac only | Connected |
| WorkDrive | `ShareController.isConnected` | Connected | Set up needed | (not listed) |
Not ready is "Set up needed" everywhere. Colour never carries the state alone: the word is always there.

## 3. Setup guide

`Welcome → Sign in → Connect → Zoom → Workspace → Permissions → YouTube → Cues → Finish`

- **Sign in** (`AccountGuideStep`): only in a build with an Account tab. Optional. Says why (connections and sessions follow you; nothing is lost if you skip). Sign in / waiting with the code and Cancel / signed in with Sign out. The footer button reads "Skip for now" until signed in, then "Connect your services".
- **Connect** (`ConnectGuideStep`): one step, one card per connector (icon, name, status, one line, a button, Skip). Zoom's button, "Set up your own Zoom app" (or "Edit setup…" once ready), goes to the **Zoom** step, the own-app guide, because Greenroom's Zoom sign-in is Coming soon. YouTube's, "Connect YouTube" / "Add a channel", goes to the **YouTube** step. WorkDrive's connects in the browser; faded with "Sign in to Greenroom first." until signed in. Skip marks the card "Skipped for now" with Undo; Finish lists it as skipped. The footer button reads "Set up Zoom".
- **Zoom** and **YouTube** stay as the detailed steps they were (the own-app guide, the channel sign-in). The deep links (`openZoomSetupGuide(at:)`, `openYouTubeSetupGuide(at:)`, the permission spots) land on them unchanged. Back from Zoom returns to Connect.
- **Finish** gains a "Connections" row (for example "Zoom: connected · YouTube: skipped").
- The Welcome page's three rows are now: Connect your services · Make it yours · Add what you need.

## 4. Words (one place: `ConnectionsRules`)
Use **connector** only in code and docs. In the app: **Connections** (the tab and the group), **Connect** / **Disconnect** (WorkDrive, YouTube channels), **Set up your own Zoom app** (Zoom), **Add a channel** (YouTube), **Your own app** (the section), the four state words above, "Sign in to Greenroom" (never "Sign in" alone where Zoom or Google could be meant). Zoom's own sign-in is "Sign in with Zoom" and is Coming soon. The web Connections page (`/app/account/`) already says Connect / Disconnect / Use your own app; no wording there needed to change.

Every pointer to the old places now says the new path: `Settings → Connections → Zoom` and `Settings → Connections → YouTube` (error strings in `YouTubeAuth`, `ZoomUserAuth`, `ZoomRouteRules`, `ZoomSetupCheckRules`, `ZoomMeetingSDKClient`, `ZoomCredentials`, `CoordinatorController`, Home's "Set up Zoom in Settings → Connections → Zoom", the public guide pages in `docs/`).

## 5. Where it lives
- Pure: `App/Account/ConnectionsRules.swift` (`ConnectorState`, `connectorState`, `channelsLine`, `connector(forTabID:)`, `listed`, `guideCards`, the guide's words); tests in `Tests/ConnectionsRulesTests.swift`, `Tests/HomeTilePanelRulesTests.swift`.
- Pieces with plain values: `App/UI/ConnectionsPieces.swift` (`ConnectorDot`, `ConnectorIcon`, `ConnectorHeader`, `ConnectionsShell`), `App/UI/ConnectGuideSteps.swift`.
- Live: `App/UI/ConnectionsTab.swift` (`ConnectionsNav`, `ConnectionsTab`, `WorkDriveConnectorPage`), the Zoom and YouTube pages take the header as `header:`.
- Render: `scripts/render/connections.sh` → `.context/connections-ux/`.

## Not done
- No real click-through: sign-in, the conflict question, Connect WorkDrive and the YouTube channel add were not run.
- YouTube's header has no button of its own (its Add a channel is in section 2); if the owner wants one in the header, the channel list's button would move there.
- Zoom's primary action is the same one the old Zoom tab had ("Set up…"); it does not change when Zoom's own sign-in opens (the choice row handles that, phase 3 of `connections.md`).
- "Skipped" on the Connect step is not saved past closing the guide.
