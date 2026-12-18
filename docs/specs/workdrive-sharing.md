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
