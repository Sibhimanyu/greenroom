# Sharing a session through Zoho WorkDrive

Branches: sibhimanyu/workdrive-share, then sibhimanyu/crew-v2-wdcarrier (2026-12-18). A session goes to other Greenroom accounts in its EDITABLE form (layers, voices, slides, notes, edits, saved versions), not as a flat video. WorkDrive is only the carrier: people press Share, type an email, and open it from "Shared in Greenroom". YouTube stays the way to WATCH.

Status: built and tested against in-memory fakes (Mac) and fake fetch (server). NOT tested live. The Greenroom Web client has been whitelisted in the Zoho org; the owner still has to set the server env vars, register the redirect URI and make three tables (see "What the owner sets"). The calls that could not be read from Zoho's documents are listed under "Unverified calls" and sit in one file, `App/Share/LiveWorkDriveClient.swift`.

## Terms

**Package**: the WorkDrive folder `Greenroom/<session folder name>` in the sharer's My Folders. **Manifest**: `greenroom-share.json` at its root. **Shared**: the sidebar page listing packages others shared with me. **Update share**: upload only what changed since the last upload.

## Sign in (replaced 2026-12-18: see "WorkDrive as the hidden carrier", W70 and on)

- W1. There is ONE Zoho OAuth client, the server-based "Greenroom Web" client. Its secret lives only on the Greenroom service (AppSail env `ZOHO_CLIENT_ID`, `ZOHO_CLIENT_SECRET`); nothing on the Mac holds a Zoho key. The old Mac-side Mobile client, PKCE sign-in, `ZohoOAuth.plist`, Keychain item "Greenroom Zoho" and Settings > WorkDrive tab are gone.
- W4. Data centre hosts are never hardcoded to one: the service reads the region from the callback's `accounts-server` / `location`, keeps it as `dc` and sends it with each token; the Mac derives API, upload and download hosts from it (us, eu, in, au, jp, ca, cn, sa, ae).
- W5. Scopes (asked by the service): `WorkDrive.users.READ, WorkDrive.team.READ, WorkDrive.files.ALL, ZohoFiles.files.ALL`.
- W6. The refresh token is stored on the service, encrypted (AES-256-GCM, key from `WORKDRIVE_TOKEN_KEY`, else derived from the secret) in `WorkDriveLink`. The Mac gets only short-lived access tokens (`GET /api/workdrive/token`), kept in memory, renewed two minutes early, once however many calls ask.
- W8. Disconnect (`POST /api/workdrive/disconnect`) revokes the refresh token at Zoho (best effort) and deletes the row.

## The package

- W10. One WorkDrive folder per session, mirroring the session folder file by file, so a later edit uploads only new small files (saved versions are immutable files, see `docs/specs/editor-versions.md`).
- W11. Skipped, because the app rebuilds them or they were never finished: `frames/` (report stills), `audio-for-transcription.wav`, `Replay ...` buffer dumps, `Clip ...` exports (rebuilt from the marks), `presentation-with-notes.mp4`, live `*.jsonl` logs (their final `.json` goes; `notes.jsonl` is final data and goes), `take-in-progress.json`, `pending-clips.json`, hidden files, `*.part` and `*.tmp`. Kept although big: the take MP4, layers and masks (editing needs them), voices. Rule: `ShareIncludeRules`.
- W12. Chat files (`*.chat.*`) go when "Chat messages" is on (default on). Question files (`*.questions.*`) go when "Audience questions, with names" is on (default off, because they carry names people gave).
- W13. `greenroom-share.json`: `format` (1), `greenroomVersion`, `title`, `sharerName`, `sharerZuid`, `created`, `updated` (ISO 8601), `includesChat`, `includesQuestions`, `lengthSeconds`, `files` [{`path`, `size`, `hash`}]. Reading is tolerant (missing keys take defaults, unknown keys are ignored); a newer `format` is refused with "made by a newer Greenroom". It is uploaded last, so a receiver never sees `updated` change before the files are there.
- W14. Hash: SHA-256 of the whole file up to 16 MiB; above, SHA-256 of the size and three 1 MiB samples (start, middle, end), prefixed `sample:`. Cheap enough to run on multi-GB layers; a finished recording is replaced, not edited in place.
- W15. Saved versions and the edit document name media as `joins` and `music` with `path` and `relativePath`. In the uploaded copy: a file inside the session folder gets its relative path; anything else (another folder, a sibling session, Music) is copied into `shared-media/<8 hex>-<name>` and the path rewritten. The sharer's own absolute paths never appear in the package. The user's files are never changed (`SharePathRules.rewrite`, deterministic, so its hash is stable).
- W16. A file the edit uses that is no longer on the Mac stops the share with a line naming it ("These files are used by the edit but are not on this Mac any more: ...").
- W17. An update compares the new file list with what was uploaded (`ShareDiffRules`): new or changed files go up, files gone locally are trashed in WorkDrive, the manifest goes last. Nothing changed uploads nothing.
- W18. Upload order: small meaningful files (session.json, edits, versions, transcript), voices, layers, then the biggest.
- W19. Upload size: files up to 250 MB use `POST /upload` (multipart, streamed from a temp file); larger use the stream upload server `POST {upload host}/workdrive-api/v1/stream/upload`. Zoho recommends a chunk API above 1 GB, but its session call (`create-session-for-revision-upload`) only revises an EXISTING file and its chunk call is not documented, so there is no resume inside one file: a failed file restarts, and files are per layer so that costs one layer.

## Sharing from Greenroom

- W20. The Watch page's Share popover has a "Share with a Greenroom user..." button; the Sessions grid's card menu has the same item. Both open the Share sheet.
- W21. The sheet: Greenroom sign-in and Connect WorkDrive when needed, People (emails separated by commas, semicolons, spaces or new lines; bad ones are named), Can view or Can edit, what is included with a size estimate and the two switches (W12), Share. No note (no mail is sent). Amber "Leaves this Mac" (DESIGN.md).
- W22. The upload runs in the background, one at a time. Its state is saved in `Application Support/Greenroom/Sharing/shares.json` (atomic) after every file, so it carries on after a restart: at launch an open job is resumed when signed in.
- W23. The Mac is kept awake while it runs (`StayAwake.Hold.shareUpload`, "Greenroom is uploading a shared session").
- W24. An upload waits while a recording runs (a take has priority) and says so on the pill.
- W25. A calm pill at the bottom of the window (`SharePill`, like `SaveProgressPill`): "Sharing <name> - 37%", a bar, Cancel. A notification says when it is done.
- W26. After sharing the card says "Shared with 2 people - Updated 3 min ago", lists who has it (the host can remove a person) and the latest saved versions. "Update share" appears when local files differ (or a job was left open); "Add people..." shares again; "Stop sharing" asks "delete the shared copy?" (keep or delete the copy in the sharer's WorkDrive), removes everyone's access and forgets the record. Copies others already downloaded stay with them. The session on this Mac is never deleted. Not hooked into Trash on the Mac: moving a session to the Trash does not stop its sharing.
- W27. Each file is retried with a growing wait (2, 4, 8 ... up to 60 s, five tries) for network, rate-limit and Zoho server trouble. A name clash (409) from an earlier, interrupted run puts a new top version over the file. Storage full, signed out, admin block, too big stop the job with a plain line; the record keeps what is done.

## Plain words for problems

- W30. `ShareProblem` has one sentence per case and one mapping from an HTTP status, a Zoho error id or a URL error: admin block ("Your Zoho admin hasn't allowed Greenroom yet. Ask them to allow it, then try again."), signed out, no network, storage full (team or My Folders), too big for the edition, share gone or access removed, name exists, plan suspended, slow down, virus, Zoho trouble.
- W31. The admin block is recognised by its words in the callback (`error`, `error_description`), in a token answer, or in an API error. When the sign-in window is closed with no answer (the admin page has no way back), a line under the button says what that page may mean.
- W32. UI strings have no em dashes.
- W33. No error message ever contains a token or the secret.

## Shared (retired 2026-12-18)

The old "Shared with me" page and its WorkDrive share/permission calls are gone. One list remains: "Shared in Greenroom" (`AccountSharedPage`), W80 and on. W42 (states), W43 (refresh on open, every minute while on screen, Refresh button), W44 (download into `~/Documents/Greenroom/Shared/<title> (from <name>)/`, small files first, `.part` resume, size checks, safe paths), W45 (hidden `.greenroom-shared.json`, per-file hash, `localize`) and W46 ("Remove from this list" hides the row) still hold; the state "In WorkDrive" is now "Not on this Mac". W47 (send back) is replaced by saved versions (W90).

## Architecture

- W50. `WorkDriveClient` (the sharer's own WorkDrive) with `LiveWorkDriveClient`; `PackageService` and `PackageSource` (the service) with `CarrierClient`; test fakes `FakeWorkDriveClient`, `FakePackageService`. Pure decisions in `ZohoRules`, `CarrierRules`, `ShareProblem`, `ShareManifestRules`, `ShareStateRules` (Foundation only). `ShareEngine` and `ShareReceiver` have no UI. `ShareController` is the one app-side owner; views are thin.
- W51. Launch reads only the small records files; a job left open resumes when signed in and connected.

## Settings and developer test

- W60. Settings > Account > WorkDrive (only when signed in to Greenroom; the Account tab is Debug-only for now): Connect WorkDrive, status with the data centre, Disconnect, the message when the server is not set up. The Share sheet and the Shared page carry the same buttons, so a release build can connect too.
- W61. DEBUG only: "Test WorkDrive" in the same tab signs in, lists the user, creates a test folder, uploads a made-up file and a new top version, lists, downloads (with and without Range), reads shared-with-me and permissions, and trashes the folder. Never uses a recording. It does not ship.

## WorkDrive as the hidden carrier (2026-12-18)

Terms: **Connect**: the person (a Greenroom account) lets the service use their WorkDrive once. **Package**: as before, in the SHARER's WorkDrive. **Library session**: the service's row (`LibSession`) that carries the people (`LibAccess`) and, in `LibPackage`, where the package lives.

- W70. Connect once per Greenroom account. Mac "Connect WorkDrive" (`POST /api/workdrive/connect` answers a link with a signed 10-minute ticket; the browser opens `/api/workdrive/connect?t=`, which redirects to Zoho consent; Zoho returns to `<origin>/api/workdrive/callback`, which exchanges the code with the secret and stores the encrypted refresh token in `WorkDriveLink` (user_id, dc, refresh_token, scopes, created, updated). The page says "WorkDrive is connected". The Mac polls `GET /api/workdrive/status` until connected (five minutes at most). Not configured: "WorkDrive isn't set up on the server yet." (`ShareProblem.notSetUp`); Zoho refuses a refresh later: "WorkDrive needs to be connected again" (`.reconnect`).
- W71. Share = Greenroom share. The Share button takes emails and Can view / Can edit. Under the hood: `POST /api/library/packages {key, title}` finds or makes the library session (key = the local folder name, safe alphabet); `ShareEngine` uploads the package to the sharer's WorkDrive exactly as W10 to W19 (resumable, progress on the pill, big files straight Mac to WorkDrive); `POST .../package {folderId, size, lengthSeconds}` publishes; `POST .../share {email, role: view|edit}` per person. Roles are stored in `LibAccess.role` as `invited` (view) or `editor` (edit). The host and operators invite; only the host removes. A person's access is checked on every package call (404 for anyone not on the list).
- W72. Not published until the manifest is uploaded and publish succeeded; nobody is told about a half-uploaded share (W27 unchanged).
- W73. Ending: "Stop sharing" calls `POST .../package/remove {deleteCopy}`: the service forgets the package, versions and (for a package-only session) the people; with `deleteCopy` it also trashes the folder with the owner's token.
- W80. Receiving needs only a Greenroom sign-in with the invited email. "Shared in Greenroom" lists every session shared with the account; one with a package says "Can edit"/"Can view", whether it is on this Mac and shows "Open in editor". Open in editor downloads first when needed (W44), then opens the editor on the take.
- W81. Download access: `POST .../package/access {paths}` makes short-lived external WorkDrive download links (view role, expiry date) for the asked files with the SHARER's token, server side; the Mac downloads straight from WorkDrive with no token. Chosen over proxying (our server would carry every recording) and over handing out the token (it can do everything the sharer can). Price: a minted link works for anyone who has it until it expires (WorkDrive dates are whole days, so up to a day), even after the person is unshared; unsharing stops new links at once.
- W82. A sharer whose connection broke: others see "<name> needs to reconnect WorkDrive in Greenroom."
- W90. Collaboration is versions only. A Can-edit person's Save in the editor (and the host's) keeps the version locally as always (`<take>.versions/<id>.version.json`, docs/specs/editor-redesign.md R137 to R150) and then sends that one small file (`POST .../package/versions {name, text}`; text = an envelope `{greenroomVersionUpload: 1, path, content}`, at most 2,000,000 characters) which the service puts in a `versions` folder of the package with who and when (`LibVersion`). No locks, no merging: two saves close together are two versions. Recordings are never uploaded by an editor.
- W91. Unsent versions wait in `Application Support/Greenroom/Sharing/pending-versions.json` and go when the network is back (checked at launch and on each save).
- W92. Everyone with the session sees "Meera saved a new version · 4:12 pm" (the card for the host, the row's detail for others) and can open any version: "Open" fetches the versions into the local copy's `<take>.versions/` (never replacing a file) and opens the editor, whose History lists them. A person with Can view cannot save versions (the server refuses).
- W99. Plain words and no em dashes as in W30 to W33; `ShareProblem` gained `notSetUp`, `notConnected`, `reconnect`, `ownerNotConnected`; a Zoho 401 now means "reconnect", a service 401 "signed out of Greenroom".

### What the owner sets

AppSail env `ZOHO_CLIENT_ID`, `ZOHO_CLIENT_SECRET` (optional `WORKDRIVE_TOKEN_KEY`, `PUBLIC_ORIGIN`); the redirect `<origin>/api/workdrive/callback` on the Zoho client (Development: `https://greenroom-50047860247.development.catalystappsail.in/api/workdrive/callback`); Data Store tables `WorkDriveLink`, `LibPackage`, `LibVersion` (columns in `server/questions/README.md`). A CLI deploy replaces console variables: use `scripts/appsail-deploy-dev.sh` with the gitignored `scripts/appsail-dev.env`.

### Unverified in the carrier

The external-link call (`POST workdrive/api/v1/links`: body, role id 34, date format, which answer field holds the download address, that the link downloads without sign-in and honours Range), the upload answer shape on the server, empty strings in Data Store text columns, and the whole consent and refresh flow against real Zoho. All server calls sit in `packages.js` / `workdrive.js`; the Mac side has no Zoho call that was not already in `LiveWorkDriveClient`.

## The cloud without sharing, and the Sessions library (2026-12-18, branch sibhimanyu/crew-v2-cloud)

Owner: "Since I can share using WorkDrive they'll be stored in the cloud, right? I should also have an option to just store in the cloud even without sharing. The desktop app Sessions page should be neat and remodelled to handle edited versions, with a cloud symbol for cloud ones in WorkDrive, and the cloud ones and shared ones show on the web interface." Status: built and tested against fakes (Mac rules, node tests); NOT tested live (needs the owner's WorkDrive, see "What the owner sets"). Pure rules: `App/Share/CloudRules.swift` (`Tests/CloudRulesTests.swift`, `Tests/SessionsCloudQueryTests.swift`).

- W100. Save to cloud: any session on this Mac can be saved to the signed-in account's own WorkDrive without sharing. It is the SAME engine as sharing (W10 to W19, W22 to W27: one upload at a time, progress on the pill, Mac kept awake, waits while a recording runs), run with no people: a `ShareRecord` with empty `recipients`; the service makes the library session (owner access only) and `publish` marks it ready. Sharing a session implies it is in the cloud (the Share sheet finds the record and adds people). Cloud-only records show no "Shared with" line; `ShareCardSection` only shows its managed block when there are recipients.
- W101. "Save new sessions to the cloud automatically" (Settings > Account > WorkDrive, off by default, per Mac: `saveNewSessionsToCloud`). `CoordinatorController` posts `.sessionFolderFinished` when a session folder that kept something is done; `ShareController` waits six seconds, checks the account and WorkDrive (`CloudRules.shouldAutoSave`), and saves. Cloud saves asked for while an upload runs wait in a queue.
- W102. Saved versions of an edit go up as small version files while the session is in the cloud (the existing W90 path: any record with a library session id), so the cloud copy never needs the big files again.
- W103. Stop sharing keeps the session in the cloud: "Stop sharing, keep it in my cloud" removes every person (`unshare`) and leaves the package; "Stop sharing and delete the cloud copy" is the old `package/remove {deleteCopy: true}`. The old "keep the shared copy" option (a WorkDrive folder the service no longer knew) is gone.
- W104. Remove from this Mac frees the space: the session folder goes to the Trash (never unlinked), the record stays. Offered only when the cloud copy is whole (not uploading) and nothing changed since the last upload (`CloudRules`: "Update the cloud copy first"). An update on a record whose folder is gone is refused, so an empty folder is never read as "every file deleted". Delete everywhere asks, trashes the WorkDrive folder with the owner's token through the service (`package/remove {deleteCopy: true}`; a folder already gone counts as done) and removes the library entry; the folder on this Mac is not touched.
- W105. Download of a cloud-only session of your own: the receiver machinery, into the Sessions folder under the session's own name (the library's `cloud.key`), then a record that already knows its cloud copy (`cloud.folderId`, the manifest's files as uploaded), so nothing is uploaded again. A session shared with you downloads into `Shared/<title> (from <name>)/` as before (W44).
- W106. The service's list now carries, for any session with a package: `cloud: {key, folderId, ready, size, lengthSeconds, updated, versions}` (`key` and `folderId` only for the owner) and, for the owner, `sharedCount`; `GET /api/library/packages` lists the owner's own packages. `create` takes `started` and `lengthSeconds` so a package-only session has its real date and length on the web.

### The Sessions page as a library

- W110. Sidebar: Library (All sessions, On this Mac, In the cloud, Shared with me; each with a count), Kind (Meetings, Recordings, Presentations), Needs you. "Shared in Greenroom" is no longer a page of its own: those sessions are rows in the same list (filter "Shared with me"), found by the library rows; a downloaded one is the same row as its folder on this Mac. Search covers titles, kinds and (for shared ones) the owner.
- W111. Every row says where it is kept with a status chip (amber, because it leaves the Mac): `icloud.and.arrow.up` "Uploading 42%", `icloud` "In the cloud", `icloud.and.arrow.down` "Cloud only" or "Not on this Mac"; plain chips for `person.2` "Shared with 2 people" / "Shared with you" and `clock.arrow.circlepath` "3 versions"; "Upload stopped" when the last upload failed. A session only on this Mac shows no chip. A session with no folder here has the cloud glyph as its picture and Open and Download on hover.
- W112. A session's page has a Cloud card (where it is kept, Save to cloud, Update the cloud copy, Remove from this Mac, Delete everywhere; each button is faded with its reason when it cannot run: sign in, connect WorkDrive, another upload running, changes not sent yet) and a Versions section: every saved version, who and when, whether it is on this Mac, in the cloud or both, "Latest", and "Showing now" for the one Watch is on. Open puts it in the editor as the working draft; a version only in the cloud is fetched first; unsaved changes in the editor are never replaced (a line says so).
- W113. A session with no folder here opens `CloudSessionPage`: status, Download, Open in editor (downloads first), Delete everywhere (own sessions), the cloud's versions, and the video link, notes and questions read from the service.
- W114. Empty and signed-out states explain: "Nothing in the cloud yet" with Sign in to Greenroom, then Connect WorkDrive, then "Choose Save to cloud on a session"; "Nothing shared with you yet" with the sign-in hint.
- W115. `greenroom://session?id=<library id>` (the web page's "Open in the Mac app") brings the app forward on Sessions and opens that session (the local folder when this Mac has it, else its cloud page).
- W116. Web: `/app/sessions/` shows cloud sessions with a cloud badge, versions and "Shared with N" or "Only you" and an All / In the cloud filter; Shared with me shows the shared ones with Can edit / Can view; the session page says "Stored in <owner>'s WorkDrive" with the Versions list, Open in the Mac app and (owner) Delete from the cloud. No download of big files in the browser.

Unverified: the real upload, publish, trash and download against Zoho; the length shown for an auto-saved session depends on reading the video on this Mac.

## Web preview of the cloud video (2026-12-18, branch sibhimanyu/crew-v2-preview)

The owner asked: after uploading a session to the cloud, can it be previewed in the web interface? Yes: the session page plays it.

- W127. `GET /api/library/sessions/<id>/preview` (anyone with access: owner, crew, invited, editor) answers `{kind: export|recording, name, type, size, url, poster?, expiresAt, maybeUnplayable}` or 404 `no_package` / `no_video`, 409 `owner_not_connected`. `url` is `/api/library/sessions/<id>/preview/stream?t=<ticket>`, never a WorkDrive address.
- W128. Which file plays (`PackagesRules.pickPreview`, from the package's file list, the manifest's `files`): video files only (.mp4 .m4v .webm .mov); never the editor's pieces (a folder ending " layers", " voices", "frames", "versions", or a file named screen, camera, camera2, mask, mask2). Tier 1 is an export (name or a folder says edited, export or render); if there is none, tier 2 is the main recording. Inside a tier: a browser format before .mov, then the shallowest path, then the biggest, then the name. A cloud copy with no such file has no preview. Poster: an image at the package root named thumbnail, poster, cover or preview (none is written today, so usually no poster).
- W129. PATH CHOSEN: a streaming proxy on our server, not WorkDrive external links. Reason: whether `POST /links` addresses answer Range and play in a `<video>` is unknown, while `download.zoho.in/v1/workdrive/download/<resource_id>` with the owner's token was seen answering 206. The ticket is HMAC-signed (`preview-hmac` key derived from the same secret as W-tokens), carries session, file, user and email, and lasts one hour. EVERY stream request re-checks: signature and expiry, session in the URL equals the ticket's, the person still has access (owner or a `LibAccess` row), the package still exists, the file is still in the package. Unsharing stops an old address at the next request.
- W130. The proxy (`packages.stream`, called from `app.js` before the library router): single `Range` only (suffix ranges and lists get 416), no Range or an open end means one chunk from there; one answer carries at most 32 MB (the player asks again), so a 8 GB file is never pulled in one go. It forwards `Range` with the owner's token, answers 206 with `Content-Range` and `Accept-Ranges`, and pipes the body through a byte cap (no buffering). If WorkDrive ignores Range it answers 200: fine from byte 0 (cut at the asked bytes), 502 from the middle. 15 s to first byte, 30 s without data aborts; at most 4 streams per person and 8 in all (429 with Retry-After), released when the answer ends or the viewer leaves. CSP: `media-src 'self'` only.
- W131. Page: with no YouTube id and a ready cloud copy (`AppRules.videoSource`), the video slot is an HTML5 `<video>` (poster if any). Notes, questions and reaction bars with a take time seek it and the current item is highlighted, as with YouTube. A file this browser cannot play (checked with `canPlayType`, and on a decode error) shows "This recording can't play in the browser. Open it in the Greenroom app." with the Open in the Mac app button. On a network or expired-address error the page asks once for a fresh address and carries on from the same moment. Localhost demo: session "Launch keynote edit" (302) plays `app/demo-clip.mp4`, a generated test pattern (no footage of anyone).
- Unverified live: the real stream against Zoho with a signed-in browser (everything above is tested with a fake WorkDrive), Range behaviour on very large files, HEVC/.mov in Safari vs Chrome, Safari with the demo clip (the static server does not answer Range).

## Source of truth for a cloud copy (2026-12-19, branch sibhimanyu/crew-v2-cloudstate)

Owner reports: a canceled "Save to cloud" still read "In the cloud" on the web ("Waiting for the Mac app to finish uploading", 0 versions), and the Sessions lists showed only an icon where a picture should be. The owner's diagnosis: "this is an architecture issue of source of truth." Before this, "ready" was inferred from `LibPackage.folder_id` being filled, and the Mac and the web each guessed. Now there is ONE owner of the state: the server's `LibPackage` row, moved only by the state machine in `server/questions/appsail/package-state.js`. Both the web app and the Mac draw what it says. Status: built and tested against fakes (node tests, XCTest); NOT run against live WorkDrive or the new Data Store columns.

```
 (create) -> pending --begin--> uploading --commit (WorkDrive checked)--> ready
                |                  |   ^                                   |
                | cancel / fail    |   +------------- begin (an update) --+
                v                  v
             canceled / failed ----+--- begin (try again) --> uploading
 stale = pending or uploading with no word from the Mac for 10 minutes. COMPUTED ON READ, never stored.
```

| Event | Allowed from | Goes to | Notes |
|---|---|---|---|
| `begin {folderId, totalBytes}` | pending, uploading, ready, canceled, failed | uploading | also a retry after a crash, and an update of a ready copy; progress reset |
| `progress {doneBytes, totalBytes}` | uploading | uploading | the Mac says it at most every 5 s and only when the percent moved |
| `commit {folderId, files[], ...}` | uploading ONLY | ready | the server lists the WorkDrive folder and requires the manifest (`greenroom-share.json`), the main video and the poster (path, id, size) to match; a mismatch answers 409 `verify_failed` and moves the copy to failed |
| `cancel` | pending, uploading | canceled | a FIRST upload (nothing ever committed) is forgotten: the row, the package-only session and its access go, and the partial WorkDrive folder is trashed (best effort); an UPDATE becomes canceled and the previous version stays live |
| `fail` | pending, uploading | failed | told by the Mac when an upload cannot go on |
| anything else | | refused | 409 `illegal_transition` (commit without begin, cancel of a ready copy, progress when not uploading, commit after cancel or fail, ...) |

- W140. "In the cloud" means a committed copy exists (`committed > 0`), never that a folder id is stored. The one clause that bridges older rows: a row with no `state` and a `folder_id` (uploaded before this) counts as ready.
- W141. The previous ready version stays the live one: while an update is uploading, canceled or failed, `cloud.ready` stays true (preview, downloads, versions and sharing keep working) and `cloud.state` says what the attempt did ("Updating 42%", "Update canceled", "Update didn't finish"). Caveat: an update writes into the same WorkDrive folder, so a canceled update can leave some files in WorkDrive newer than the manifest the live version was committed with; a true folder swap (upload into a new folder, commit swaps the pointer) is a later step.
- W142. Every list and session answer carries `cloud: {key, folderId (owner), ready, state, percent, updating, size, lengthSeconds, updated, committed, versions, thumb?}`. `hasPackage` means ready. The web draws it (`rules.js` `cloudState`/`isReady`): badge "In the cloud" only when ready; "Uploading 42%", "Upload canceled", "Upload didn't finish" otherwise; the "In the cloud" filter and count use ready only; the session page's cloud card shows the same state, no "Open in the Mac app" for a video that is not there ("Open the Mac app to try again" instead), Versions only when ready, Delete from the cloud stays.
- W143. The Mac's `ShareRecord` and `CloudStatus` are a CACHE: `CloudMerge.status` takes the service's `RemoteCloudState` (`CloudLifecycleRules.swift`), and `ShareReconcileRules.reconcile` corrects the records against the library rows on launch, whenever the list arrives and after each upload (a copy deleted on the web is forgotten here; "finished" is only believed while the service has a committed copy; records with an upload running are left alone). The only local-only state is this Mac's live progress, which it also reports. Sessions page: stopped uploads show "Upload canceled" / "Upload didn't finish" with the warning cloud symbol and offer Save to cloud again and Delete everywhere; "In the cloud" filter counts ready only.
- W144. Cancel on the Mac (`ShareEngine.canceled`, `ShareController.cancelUpload`): tells the service in a task that survives the cancel; a first upload disappears from both sides (the record is removed, the session reads "on this Mac only"), an update keeps the record and the live copy. A Mac that quits or crashes mid-upload says nothing: after 10 minutes the service reads it as stale and the web says "Upload didn't finish. Open the Mac app to try again." On the next launch the Mac asks the service first (`needsResume`), then carries on the unfinished upload by itself (it begins again, which is legal from every state); the Activity row's Cancel is the discard. (Not built: a separate Resume or Discard prompt; the Activity centre already shows the resumed upload with Cancel.)
- W145. List pictures: the Mac puts `poster.jpg` (a frame 10% in, at most 640 px wide, JPEG, from the same code as the Sessions grid, `SessionThumbnails.posterJPEG`) at the package root; the commit names it and the server keeps its WorkDrive id (`poster_id`). The list answer gives a signed address `/api/library/sessions/<id>/thumb?t=...`, valid one to two hours and the SAME string within an hour so the browser's cache keeps the picture (`Cache-Control: private, max-age=3000`). `GET .../thumb` is its own small path (whole file up to 2 MB, no Range, 6 per person and 12 in all at a time, access and poster id re-checked), apart from the video stream's limits. A session with a YouTube video shows the YouTube picture first and falls back to the poster, then to the icon. The web shows 16:9 `object-fit: cover`, lazy, with a duration badge on cards and list rows (`Shell.thumb`, `R.thumbSources`). Demo data uses abstract slide drawings in `site/app/demo-thumbs/` (no people, no footage).

### Data Store columns the owner must create (not created by this branch)

Table `LibPackage`, six new columns (until they exist the service keeps the new values in memory and says `stored: 'memory'`, as for other tables): `state` (varchar: pending|uploading|ready|canceled|failed), `committed` (bigint, ms of the last commit, 0 = never), `up_done` (bigint), `up_total` (bigint), `up_at` (bigint, ms of the last word from the Mac), `poster_id` (varchar, WorkDrive id of `poster.jpg`).

## Unverified calls

Read from Zoho's documents (the .md pages and the OpenAPI files at zohowebstatic.com/sites/zweb/images/workdrive/apidocs/*.json):

| Call | Source |
| --- | --- |
| `GET users/me`, `GET users/{zuid}/teams`, `GET teams/{id}/currentuser`, `GET users/{tm}/privatespace` | get-user-info, get-all-teams-of-user, get-current-team-member, get-my-folders-id |
| `POST files` (create folder) | create-folder |
| `POST upload` (multipart: parent_id, override-name-exist, content), 409/413/507/509 | upload-file |
| `POST {upload host}/workdrive-api/v1/stream/upload` and its headers | upload-large-file-250mb |
| `GET {download host}/v1/workdrive/download/{id}` | download-file |
| `GET files/{id}/files` (children), `GET files/{id}` | folders.json, files-folders.json |
| `PATCH files/{id}` with status 51 (trash) and 61 (delete) | files-folders.json |

UNVERIFIED (best guess, one place to fix):

| Call | What is guessed |
| --- | --- |
| Range on the download server | unknown; the code restarts the file when it answers 200 |
| `override-name-exist` as the form field name for a top version | from the upload-file doc; stream upload header `x-override-name-exist` likewise |
| What the stream upload answers | the code finds the file by name afterwards |
| Admin-block wording in API answers | matched on the words "restricted", "administrator"; the real text is not known until the admin approves |

## Next steps

Chunked resume inside a file once Zoho documents the chunk call;

## The Share modal and the chooser (W120 to W129, 2026-12-18)

- W120 One Share modal (`ShareModal`), a sheet, opened from every Share entry: the session page's Share, the chooser's Share card, the Sessions row's Share and its menu's Share, and the card after a recording. Header: thumbnail, title, length. Sections: People (email field, Return or Add, a Can view / Can edit menu per person, remove, existing people from the library), an optional note, What is included, and "Where it's stored: Stored in your WorkDrive, only people you add can open it" with progress, Cancel, and the Shared state.
- W121 The primary button reads "Share" or "Share with N people". When off it says why (`ShareModalRules.shareReason`), through `.unavailable(because:)`. Return submits, Esc closes. "Copy link to the session page" (`/app/session/?id=`) appears once the session exists on the service.
- W122 Signed out or WorkDrive not connected shows Sign in / Connect WorkDrive inside the same modal; it carries on by itself when done.
- W123 Save to cloud is one click and uploads at once, with progress in its card. Only a missing sign-in or WorkDrive opens a small setup modal, which uploads as soon as both are there.
- W124 The chooser (the session page's Share popover and the card after a recording) is three cards: Upload to YouTube, Save to cloud, Share, each with an icon and one line. Nothing says or colours "leaves this Mac" (owner decision 2026-12-18; DESIGN.md).
- W125 Each person has their own role (`ShareRecord.personRoles`, falls back to `role`). Changing someone already shared re-sends the share call (UNVERIFIED: that the service replaces the role).
- W126 Stop sharing, Delete everywhere and Remove from this Mac use one confirmation (`ShareConfirmView`). Every surface here is solid with full-contrast text, never glass over the picture.


## The web session page: who does what, and getting into the Mac app (W150 to W159, 2026-12-19)

The web page NEVER edits a session. Editing happens only in the Mac app; the page opens it, or says what is missing.

- W150 Sharing onward. The owner and anyone with **Can edit** (an operator gets Can edit automatically) can share. **Can view** and moderators cannot. An editor invites as Can view or Can edit, but only the owner removes people or changes the role of someone who already has access (an editor asking for a different role for an existing person gets 403 "Only the host can change what someone can do."). The server is the source of truth: `session-access.js` `grantFor` -> `canShare`; the web (`AppRules.sharePlan`) and the Mac (`CloudRules.shareRoute`) only follow it.
- W151 The action area of the session page (`AppRules.sessionActions`), one group, in this order. A future "Upload to YouTube" (`youtube-publish.js`) joins the end of the group (marked SLOT in `session.js` `header()`). The owner's "paste a YouTube link" flow stays as it is.

| Role | Share | Edit in Greenroom | Open in WorkDrive | If not |
|---|---|---|---|---|
| Owner | yes | yes | yes (their folder) | |
| Can edit (operator included), WorkDrive connected | yes | yes | yes (the folder shared to them) | |
| Can edit, WorkDrive not connected | yes | no: "Connect WorkDrive to edit" (links to `/app/account/#connections`) | no | |
| Can view, moderator | no | no | never | "Ask <host> for edit access to edit this in Greenroom." |

"Edit in Greenroom" and "Open in WorkDrive" need a ready cloud copy. `cloud.folderId` and `cloud.dc` are sent to the owner and to Can edit people (`cloud-copies.js`), never the key, never to Can view. The page reads whether this account has WorkDrive connected from `GET /api/workdrive/status` (a boolean `connected`; no token reaches a page). WorkDrive folder link: `https://workdrive.zoho.<dc>/folder/<folderId>` (`AppRules.workdriveFolderUrl`). UNVERIFIED: the `/folder/<id>` path and the hosts other than .com, .eu, .in, .com.au, .jp are the common pattern, not checked against Zoho's documentation (a search found the data-centre domain table but no folder link format); an unknown data centre shows no button rather than a wrong link.
- W152 People with Can edit must have WorkDrive connected (owner decision, option C): Greenroom shares the owner's session folder to them in WorkDrive as Editor (separate branch). Until that branch lands, an editor's reads and writes of the cloud copy still go through this service; they move to direct WorkDrive in a follow-up.
- W153 Platform. `AppRules.platformOf(userAgent, touchPoints)` -> mac, ios (an iPad reports a Mac but has touch points), android, windows, linux, other. `AppRules.editRoute`: only a Mac tries the app. Anywhere else the dialog "Editing needs Greenroom on a Mac" explains that viewing still works here and offers **Copy link** (the session page address, to open on a Mac and press Edit there).
- W154 No app installed (Mac browser). Edit in Greenroom shows "Opening Greenroom…" and opens `greenroom://session?id=<id>` in a hidden frame. If after `APP_WAIT_MS` (1.8 s) the page was neither hidden nor blurred (`AppRules.appTookOver`), the dialog "Don't have Greenroom yet?" opens: a primary **Download Greenroom for Mac**, three steps (install and open; sign in with <the account's email>; the session waits under Shared with you and opens by itself) and **Try again**. The download link is the one the docs site uses: the newest non-draft, non-prerelease GitHub release with a `.dmg` asset (`AppRules.pickDownload`, same rule as `docs/download-link.js`), falling back to `https://github.com/Sibhimanyu/greenroom/releases/latest`; the CSP allows `https://api.github.com` for that one lookup. A browser's own "Open Greenroom?" prompt blurs the page, which counts as the app taking over; cancelling it returns focus.
- W155 The Mac's `greenroom://session?id=` (`SessionLinkRules`, `AppDelegate`, `CloudHooks`): (a) Cold launch: the link arrives before the coordinator exists; `AppDelegate.showSessionsPage` waits up to 5 s for it, and the id is kept in `ShareController.pendingLibraryOpen` until the Sessions page is up. (b) Not signed in: a banner "Sign in to open this session" (Sessions page) keeps the id; signing in opens the session. (c) Signed in as another account: after one fresh library read, if the session is not in the list, the banner reads "This session is not shared with <email>" with **Switch account** (signs out, signs in, then continues to the session). (d) Offline: "Couldn't reach Greenroom" with Try again, never a verdict. (e) Can edit and WorkDrive not connected: "Connect WorkDrive to edit" (W152), the session opens once it is connected. Shared sessions still appear under "Shared in Greenroom".
- W156 The Mac's Share follows W150. `CloudRules.shareRoute`: owner -> upload this folder and invite (the Share modal); Can edit on someone else's session -> `OnwardShareView` (people by email as Can view or Can edit, nothing uploaded, list read-only); Can view -> no Share anywhere (menus, the chooser, `CloudRules.actions`). Before this change a downloaded copy of someone else's session offered the owner flow to everyone.


## Option C: editors work in the owner's WorkDrive folder (W160 to W172, 2026-12-19)

Decided 2026-12-19. This branch (grants, server) covers W160 to W167 and W172. W168 to W171 (editor save by direct upload, renders, which video plays, tokens) come in the next branches. Plan: `.context/plans/option-c.md`.

- W160 Greenroom's list (`LibAccess`) is the authority. WorkDrive permissions follow it. Greenroom never touches a permission it did not create (an existing one for the same email is recorded with an empty `perm_id` and never removed).
- W161 Roles:

| | Owner | Can edit (active) | Can edit (not active yet) | Can view |
|---|---|---|---|---|
| WorkDrive needed | yes | yes | (missing) | no |
| Preview/download | relay | own token, relay fallback | relay | relay |
| Save versions | direct | direct | queued on Mac | no |
| Send render | direct | direct | no | no |
| YouTube publish | yes | yes | yes (server side) | no |
| Share onward | yes | yes | yes | no |

- W162 A Can edit person whose grant is not active acts as Can view, stays listed as Can edit, and sees a status line (`edit:{state,message}`).
- W163 Applying: when someone is Can edit (operators seeded at End session by `seedCrew` included) AND has WorkDrive connected AND the copy is ready (`committed > 0`), the server shares the package folder to them as Editor: `POST {api}/workdrive/api/v1/permissions` `{data:{type:"permissions",attributes:{resource_id, email_id, shared_type:"personal", role_id:5, send_notification_mail:false}}}` with the OWNER's token and the editor's ZOHO email (from `users/me` at connect, kept in `WorkDriveLink.zoho_email`). The permission id is `data[0].id`. If they connect later, it applies then. Before adding, the folder's permissions are read (`GET files/<folder>/permissions`); an existing one for that email is adopted, not added.
- W164 Removing or downgrading: `DELETE permissions/<id>`. Greenroom access ends at once; the WorkDrive removal is retried until done (state `removing`, shown to the owner in `pendingRemovals`), including after the owner reconnects.
- W165 `LibGrant` states per (session, email): `needs_connect`, `needs_copy`, `applying`, `active` (perm_id), `refused` (code, sticky until their Zoho email changes), `owner_offline`, `removing`. Pure rules (wanted, actual) -> action: `grant-rules.js` `decide`.
- W166 Self-heal: a session's grants are re-checked after share, unshare, role change, `seedCrew` and the package commit; after a WorkDrive connect (everything granted to that email, and an owner's own sessions); on `package/direct`; and by a sweep from `app.js` (at most once a minute per instance) for grants in applying/removing/owner_offline whose `next_at` passed, grants unchecked for 6 hours, and editors with no row yet (the migration: there is no script). Re-adds a missing Greenroom-made permission (matched by perm_id, else the stored Zoho email); never touches others. Scopes `WorkDrive.files.sharing.CREATE/READ/DELETE` are new: an owner connected before them counts as offline until they reconnect.
- W167 Direct writes use the editor's own token from `GET /api/workdrive/token`, which now answers a Mac's device token only (403 for a web cookie). A 401/403/R004 on a direct call means: ask `package/direct` again (it re-checks the grant). `package/direct` answers `{folderId, dc, grant:{state,message}, folders:{versions,media,renders}, files:[{path,id,size}]}`; folders and files only for the owner or an active editor.
- W172 Messages (no em dashes): needs_connect "Connect WorkDrive to edit this session. Until then you can view it."; needs_copy "You can edit once <Owner> saves this session to the cloud."; applying "Getting edit access in WorkDrive..."; refused (R905, R910, R911, R914, R952, R953, R955, R956, R260, R971, R973, R974) "<Owner>'s Zoho organisation doesn't allow sharing outside it, so you can view this session but not edit it. Ask <Owner> to allow outside sharing, or connect a WorkDrive in the same organisation." and, to the owner, "Meera can only view: Zoho refused to share with her (outside the organisation)."; R214 "Zoho doesn't know the email <x>. Connect WorkDrive with the account you use in Zoho."; owner_offline "<Owner> needs to reconnect WorkDrive in Greenroom before you can edit."; removing (owner only) "Ravi still has WorkDrive access until you reconnect WorkDrive."; direct refused "Your edit access in WorkDrive changed. Greenroom is checking it again." and queued "Your versions will be sent when you connect WorkDrive." (both words are for the Mac, branch 3). The code uses "they" in the owner's lines because it has only an email.

Unverified in Zoho WorkDrive: (1) folder Editor role id 5 (the share doc lists folders as 6 View, 5 Edit, 3 Organize, 7 Upload; the shared-users example shows 34); (2) cross-org personal share may always be refused; (3) whether the `WorkDrive.files.sharing.*` scopes are enough beside `WorkDrive.files.ALL`; (4) that an editor token can list, upload and stream-upload into a shared folder by id, and whose storage it uses; (5) that the Editor role can delete and re-share; (6) the DELETE permission answer and errors, and the shape of the folder permission list; (7) that `users/me`'s email equals the accepted `email_id`.
