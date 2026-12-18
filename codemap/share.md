# App/Share

Sharing a session with another Greenroom user through Zoho WorkDrive, in its editable form (spec `docs/specs/workdrive-sharing.md`, requirements W1 to W61). No server of ours: Greenroom signs in with Zoho (PKCE, public client) and calls the WorkDrive REST API directly.

## Files

| Path | Owns | Key types |
|---|---|---|
| `ZohoRules.swift` | Pure (tested): data-centre hosts from `api_domain` / `accounts-server` / `location`, PKCE, the auth address, callback reading (admin block, cancel), token answers, refresh two minutes early | `ZohoRegion`, `ZohoPKCE`, `ZohoConfig`, `ZohoAuthRules`, `ZohoTokenRules`, `ZohoTokenSet` |
| `ZohoSession.swift` | The signed-in account: Keychain item "Greenroom Zoho", code exchange, single-flight refresh, revoke on sign-out. Fake transport and keychain in tests | `ZohoSession` (actor), `ZohoTokenStore`, `HTTPTransport`, `ZohoTokenProviding` |
| `ZohoSignIn.swift` | The browser half (`ASWebAuthenticationSession`, callback scheme `greenroom`) and where the client id and secret are read (`Resources/ZohoOAuth.plist`) | `ZohoSignIn`, `ZohoCredentials` |
| `ShareProblem.swift` | Pure (tested): every failure in plain words and the one mapping from HTTP status / Zoho error id / URLError; retry and stop rules, backoff | `ShareProblem`, `ShareProblemRules` |
| `ShareManifestRules.swift` | Pure (tested): include/exclude rule, `greenroom-share.json`, hash, what an update uploads, path rewriting for files outside the session, words (sizes, "3 min ago") | `ShareIncludeRules`, `ShareManifest`, `ShareHash`, `ShareDiffRules`, `SharePathRules` |
| `ShareStateRules.swift` | Pure (tested): the sharer's `ShareRecord`, the receiver's `SharedRecord`, the Shared list's state machine, download plan, folder names, emails, pill words | `ShareRecord`, `SharedListRules`, `ShareDownloadRules`, `ShareStatusRules` |
| `WorkDriveClient.swift` | The one door to WorkDrive (protocol) and the role ids | `WorkDriveClient`, `WDItem`, `WorkDriveRoles` |
| `LiveWorkDriveClient.swift` | URLSession implementation. Each call says verified or `// UNVERIFIED:` | `LiveWorkDriveClient` |
| `ShareEngine.swift` | Sharer, no UI: scan a session folder, upload what changed, manifest last, share, stop sharing; records in `Application Support/Greenroom/Sharing/shares.json` | `ShareScanner`, `ShareEngine`, `FileShareStore` |
| `ShareReceiver.swift` | Receiver, no UI: read a manifest for the list, download into `Shared/<title> (from <name>)/` with `.part` resume | `ShareReceiver`, `ShareReceivedState` |
| `ShareController.swift` | The one app-side owner (`ShareController.shared`): sign-in state, records, the running job (one at a time, waits for a recording, StayAwake, notification), the Shared list and downloads | `ShareController`, `ShareRequest` |
| `ShareViews.swift` | The Share sheet, the card under the Watch Share popover, the bottom pill, `ShareIndicator` (draws only once sharing exists) | `ShareSheet`, `ShareCardSection`, `SharePill` |
| `SharedPage.swift` | The Shared page | `SharedPage` |
| `ZohoSettingsTab.swift` | Settings > WorkDrive | `ZohoSettingsTab` |
| `WorkDriveDebugTest.swift` | DEBUG only: live check of every call, for once the admin approves | `WorkDriveDebugTest` |

## Where it plugs in

- `App/UI/SessionDetailContent.swift` (`SessionShareCard` adds `ShareCardSection`), `App/UI/SessionsContent.swift` (`SessionInspectorModel.folderPath`, `SessionInspectorActions.shareToGreenroom`), `App/UI/RecordingsView.swift` (the sheet, the card-menu item, `showShared` swaps the grid for `SharedPage`, the scan also reads `Shared/*`, opens a download), `App/UI/SessionsSidebar.swift` (section "Shared"), `App/UI/ContentView.swift` (`ShareIndicator` overlay), `App/UI/SettingsView.swift` + `HomeTilePanelRules.swift` (tab "workdrive"), `App/AppDelegate.swift` (ignores `greenroom://oauth/...`, `ShareController.resumeIfNeeded()`), `App/Recording/StayAwake.swift` (`Hold.shareUpload`).
- Build: `Config/Greenroom.xcconfig` (target configFile, `#include? "Secrets.xcconfig"`), `Config/Secrets.example.xcconfig`, `project.yml` build phase "Embed the Zoho client id and secret". Tests compile the Foundation-only files (see `GreenroomTests.sources`); fakes are `Tests/FakeWorkDriveClient.swift`.

## Gotchas

- A mac-wide rule: sharing never reads the Keychain at launch, only on first use or to resume a job left open (`ShareController.loaded`, `ShareIndicator`).
- `ShareProblem.adminBlock` is matched on words ("restricted", "administrator"). The real Zoho text is unknown until the admin approves.
- A save or edit made to a received session stays in its local copy; nothing is written back to WorkDrive.
- Unverified calls (share, role ids, remove permission, shared time field, Range) are listed in the spec and marked `// UNVERIFIED:` in `LiveWorkDriveClient.swift`.
