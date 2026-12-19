# App/Share

Sharing a session with other Greenroom accounts, in its editable form (spec `docs/specs/workdrive-sharing.md`, W1 to W131). Zoho WorkDrive is a HIDDEN carrier: the package sits in the sharer's own WorkDrive, the Greenroom service (`server/questions/appsail/workdrive.js`, `packages.js`) holds the one Zoho client and its secret, and people only see "Share" with emails and "Shared in Greenroom". Big files go straight Mac to WorkDrive and WorkDrive to Mac, never through the service.

## Files

| Path | Owns | Key types |
|---|---|---|
| `ZohoRules.swift` | Pure (tested): data-centre hosts, the admin-block words, "refresh two minutes early" | `ZohoRegion`, `ZohoAuthRules.looksLikeAdminBlock`, `ZohoTokenRules` |
| `CarrierRules.swift` | Pure (tested): what the service sends and expects (status, token, package, links, versions), its failures in plain words, the version envelope and path, "Meera saved a new version" lines | `CarrierRules`, `CarrierStatus`, `CarrierToken`, `CarrierPackageInfo`, `PackageLink` |
| `CarrierClient.swift` | This Mac's calls to the service (through `ServiceClient`, App/Account; `.signedOut` for no token or a 401): WorkDrive status/connect/disconnect, a short-lived WorkDrive access token (cached, single flight), package create/publish/share/unshare/remove, download addresses, versions | `CarrierClient(service:)` (`ZohoTokenProviding`, `PackageService`, `PackageSource`) |
| `ShareProblem.swift` | Pure (tested): every failure in plain words and the one mapping from HTTP status / Zoho error id / URLError; retry and stop rules, backoff | `ShareProblem`, `ShareProblemRules` |
| `ShareManifestRules.swift` | Pure (tested): include/exclude rule, `greenroom-share.json`, hash, what an update uploads, path rewriting, words | `ShareIncludeRules`, `ShareManifest`, `ShareHash`, `ShareDiffRules`, `SharePathRules` |
| `ShareStateRules.swift` | Pure (tested): the sharer's `ShareRecord` (has `sessionID`), the receiver's `SharedRecord`, the list's state machine, download plan, folder names, emails, pill words | `ShareRecord`, `SharedListRules`, `ShareDownloadRules`, `ShareStatusRules` |
| `WorkDriveClient.swift` | The doors (protocols): the sharer's own WorkDrive, the service's package calls, the download addresses | `WorkDriveClient`, `ZohoTokenProviding`, `PackageService`, `PackageSource` |
| `LiveWorkDriveClient.swift` | URLSession WorkDrive client (sharer's own WorkDrive only) and `LinkDownload` (a short-lived address, Range resume). Each call says verified or `// UNVERIFIED:` | `LiveWorkDriveClient`, `LinkDownload` |
| `ShareEngine.swift` | Sharer, no UI: scan, upload what changed to the sharer's WorkDrive, manifest last, publish and share through the service, stop sharing; records in `Application Support/Greenroom/Sharing/shares.json` | `ShareScanner`, `ShareEngine`, `FileShareStore` |
| `ShareReceiver.swift` | Receiver, no UI: download from the service's addresses into `Shared/<title> (from <name>)/` with `.part` resume; installs other people's saved versions | `ShareReceiver`, `ShareReceivedState`, `ShareVersionFiles` |
| `ShareController.swift` | The one app-side owner: WorkDrive connection state, records, the running job, the Shared list and downloads, saved versions going out (`.takeVersionSaved`, retry file `pending-versions.json`) and coming in | `ShareController`, `ShareRequest` |
| `ShareModalRules.swift` | Pure (tested, `Tests/ShareModalRulesTests.swift`): readiness (signed in, WorkDrive), what Save to cloud does when pressed (`cloudStart`), the Add field, the people list, why Share is off, words, the chooser options (`ShareOptionRules`) and the confirmation words (`ShareConfirmRules`) | `ShareModalRules`, `ShareReadiness`, `ShareOptionRules`, `ShareConfirmRules` |
| `ShareModalViews.swift` | The drawn Share modal, chooser cards, setup modal and confirmations: plain values in, closures out, SOLID surfaces and full-contrast ink (`ShareInk`), no marker for what leaves the Mac; render `scripts/render/share-modal.sh` | `ShareModalView`, `ShareChooserView`, `CloudSetupModalView`, `ShareConfirmView` |
| `ShareViews.swift` | `ShareModal` (feeds the modal from the controllers; opened from the session page, the Sessions row and menu, the card after a recording via `ShareController.pendingRequest`), `ShareChoicesSection`, the card under the Watch Share popover (people, versions, Stop sharing with the "delete the shared copy" question), the pill | `ShareSheet`, `ShareCardSection`, `SharedPeopleList`, `SharedVersionsList`, `SharePill` |
| `CloudRules.swift` | Pure (tested): where a session is kept (`CloudStatus`, symbol, words), the Library filter (`CloudPlace`), which buttons a session offers and why one is off (`CloudRules.actions`), the auto-save rule, the merged Versions list (`VersionRows`), the library rows against this Mac's folders (`CloudMerge`, `RemoteSession`) | `CloudStatus`, `CloudPlace`, `CloudAction`, `VersionRows`, `CloudMerge` |
| `CloudLifecycleRules.swift` | Pure (tested, `Tests/CloudLifecycleTests.swift`): the service's state for a cloud copy (`RemoteCloudState`, its words), the commit the Mac sends (`CloudCommit`, the main video), how often progress is told, and the reconcile of this Mac's records against the library rows | `RemoteCloudState`, `CloudCommitRules`, `CloudProgressRules`, `ShareReconcileRules` |
| `CloudParts.swift` | The drawn cloud pieces with plain inputs (so the render draws the real thing): status symbol, Cloud card, Versions list; render `scripts/render/sessions-cloud.sh` | `CloudSymbol`, `CloudCardView`, `VersionsListView` |
| `CloudViews.swift` | The controllers feed those pieces: the Cloud card and Versions on a session's page, `CloudSessionPage` (a session not on this Mac), the auto-save toggle, `CloudHooks` (confirmations, library refresh, `greenroom://session`) | `CloudCardSection`, `VersionsSection`, `CloudSessionPage`, `CloudHooks` |
| `WorkDriveDebugTest.swift` | DEBUG only: live check of the WorkDrive calls (button in Settings > Account) | `WorkDriveDebugTest` |

Shared sessions are rows of the Sessions list (sidebar Library > Shared with me; `CloudSessionPage` for one not on this Mac; the old `AccountSharedPage` is gone); the WorkDrive connect button is in `App/UI/AccountSettingsTab.swift`.

## Where it plugs in

- `App/UI/SessionDetailContent.swift` (`ShareCardSection`), `App/UI/SessionsContent.swift` (`shareToGreenroom`), `App/UI/RecordingsView.swift` (the sheet, `pendingOpenEditor` opens a downloaded session in the editor, the scan also reads `Shared/*`), `App/UI/SessionsSidebar.swift` (section "Shared": one item), `App/UI/ContentView.swift` (`ShareIndicator`), `App/Editor/EditorViewModel.swift` (`saveVersion` posts `.takeVersionSaved`), `App/Account/AccountStore.swift` (sign out calls `accountSignedOut`), `App/AppDelegate.swift` (`ShareController.resumeIfNeeded()`), `App/Recording/StayAwake.swift` (`Hold.shareUpload`).
- Tests compile the Foundation-only files (see `GreenroomTests.sources`); fakes are `Tests/FakeWorkDriveClient.swift` (`FakeWorkDriveClient`, `FakePackageService`). No Zoho key is in the app; the Zoho client lives on the service (env `ZOHO_CLIENT_ID`, `ZOHO_CLIENT_SECRET`).

## Gotchas

- Sharing needs the Greenroom sign-in (device token) and, for the SHARER only, a connected WorkDrive. Receivers never connect.
- Download addresses are external WorkDrive links the service makes with the sharer's token; that call is UNVERIFIED (see spec).
- Only small version files travel as versions; recordings are never uploaded again by an editor.
- `ShareProblem.adminBlock` is matched on words ("restricted", "administrator"); the real Zoho text is unknown until used live.
- A received copy's edits stay local until saved as a version (Can edit); nothing else is written back.

## Cloud without sharing (W100 to W119)

- Save to cloud is one click: `RecordingsView.saveToCloud` uploads at once when `ShareModalRules.cloudStart` says ready; only a missing sign-in or WorkDrive opens `CloudSetupModalView`, which uploads by itself when both are there. It is `ShareController.saveToCloud`: the sharing engine with no people. `ShareController` also owns `stopSharingKeepCloud`, `deleteEverywhere`, `removeFromThisMac`, `downloadOwn`, the auto-save on `.sessionFolderFinished` (posted by `CoordinatorController.releaseSessionFolder` / `finishTake`) and `cloudStatus(forFolder:rows:)`, which the grid and the page both use.
- The library rows (`LibraryClient.rows`, with `cloud` and `sharedCount`) are matched to folders by this Mac's record, else by the folder name's key (`CarrierRules.packageKey`), so a second Mac finds the same session.
- `greenroom://session?id=` is read in `AppDelegate.application(_:open:)`; `ShareController.pendingLibraryOpen` holds it until the Sessions page is up.
- Gotcha: a record whose folder was removed from this Mac must never run an update (it would read as every file deleted); `start` and `refreshChangeState` guard it.


## Web preview (W127 to W131)

`server/questions/appsail/packages.js` `preview` (mint) and `stream` (Range proxy with the owner's token; `app.js` `previewStream` pipes it, before the library router); rules in `packages-rules.js` (`pickPreview`, `pickPoster`, `signPreview`/`verifyPreview`, `previewRange`); route `GET .../preview` in `library.js`. Page: `server/short-link/site/app/session/session.js` (`mountCloud`), `rules.js` (`videoSource`, `canPlayHere`, `previewStale`), CSP `media-src 'self'` in `static-rules.js`. Demo clip: `site/app/demo-clip.mp4`. Tests: `server/questions/test/preview.test.js`. To change which file plays: `pickPreview`. To change chunk size, limits or timeouts: `CHUNK_BYTES` (rules), `STREAMS_*`, `FIRST_BYTE_MS`, `STALL_MS` (packages.js).
## Jobs (docs/specs/background-jobs.md)

`ShareController` registers every upload, download and version upload with `JobCenter` (`App/Jobs/`): `start` queues a `cloud:<folder>` job and marks the record open (so a queued upload survives a restart); the centre's queue starts it (`begin`) when no other upload runs, which replaced the old `queued` array. `setProgress`, `finished` and the error paths report back; its banner moved to the centre. The user's Pause is `userPause` (checked between files).

## Source of truth (W140 to W145)

Who may do what with a saved session (owner, operator, invited, crew; share, unshare, remove, video, package, save a version) lives in ONE module, `server/questions/appsail/session-access.js` (`makeSessionAccess({lib})`: `grantFor`, `seedCrew`, `share`, `unshare`, `people`, `sharedCount`, `grantedTo`, `revokeAll`); `library.js` and `packages.js` ask it and never read `LibAccess` or compare roles themselves. Tests: `server/questions/test/session-access.test.js`.

A session's cloud copy as the server reads it (is there a live copy; the `cloud` object and `hasPackage` of a Sessions-list row or a session page) is `server/questions/appsail/cloud-copies.js` (`makeCloudCopies({lib, thumbFor})`: `of`, `live`, `versions`, `view`); `library.js` and `packages.js` use it instead of reading `LibPackage` themselves. Tests: `server/questions/test/cloud-copies.test.js`.

The server's `LibPackage` row is the only owner of a cloud copy's state; `server/questions/appsail/package-state.js` is the state machine (pending, uploading, ready, canceled, failed; stale computed on read) and `packages.js` `lifecycle` applies it (`.../package/begin|progress|commit|cancel|fail`; commit lists WorkDrive and verifies the manifest, main video and poster before ready). `library.js` and `packages.js` answer `cloud.state/percent/ready/thumb`. The Mac: `ShareEngine.run` begins, reports progress (`ProgressReporter`), commits (`CloudCommitRules.make`), and on cancel or failure tells the service (`canceled`); `ShareController.reconcile` corrects records from `LibraryClient.rows`; `CloudMerge.status` reads `CloudInfo.state`. Poster: `SessionThumbnails.posterJPEG` -> `ShareScan.addPoster` -> `poster.jpg` in the package -> `poster_id` -> signed `/thumb` address in the list. Web: `site/app/rules.js` (`cloudState`, `isReady`, `thumbSources`), `shell.js` (`thumb`, `cloudBadge`), `list.js`, `session/session.js` (`cloudPanel`). Tests: `server/questions/test/package-state.test.js`, `Tests/CloudLifecycleTests.swift`.

The web session page's actions and the Mac deep link (spec `docs/specs/workdrive-sharing.md` W150 to W156): `session-access.js` `canShare` is owner or Can edit (an editor never re-roles or removes). Web: `site/app/rules.js` (`sessionActions` = who sees Share / Edit in Greenroom / Connect WorkDrive to edit / Open in WorkDrive, `workdriveFolderUrl`, `platformOf`, `editRoute`, `appTookOver`, `installSteps`, `pickDownload`), `session/session.js` (`header`, `startEdit`, `noAppDialog`, `needsMacDialog`; marked SLOT for Upload to YouTube). Mac: `App/Share/SessionLinkRules.swift` (link id, what a link does, banner words, onward emails; `Tests/SessionLinkRulesTests.swift`), `AppDelegate.showSessionsPage` (cold launch), `CloudHooks.resolveLink` + `LinkNoticeBanner` in `CloudViews.swift`, `CloudRules.shareRoute` (owner / onward / none), `OnwardShareView.swift` (Share for Can edit on someone else's session), `ShareController.shareOnward` and `linkNotice`. To change who may share: `session-access.js` first, then `CloudRules.shareRoute` and `AppRules.sessionActions`.
