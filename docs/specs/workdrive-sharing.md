# Sharing a session through Zoho WorkDrive

Branch: sibhimanyu/workdrive-share. "Way 2": Greenroom signs in with Zoho and talks to the WorkDrive REST API itself. A session goes to another Greenroom user in its EDITABLE form (layers, voices, edits, saved versions), not as a flat video.

Status: built and tested against an in-memory fake. NOT tested live: the owner's Zoho org admin blocks the OAuth client until it is approved ("Access restricted ... restricted by your administrator"). The calls that could not be read from Zoho's documents are listed under "Unverified calls" and sit in one file, `App/Share/LiveWorkDriveClient.swift`.

## Terms

**Package**: the WorkDrive folder `Greenroom/<session folder name>` in the sharer's My Folders. **Manifest**: `greenroom-share.json` at its root. **Shared**: the sidebar page listing packages others shared with me. **Update share**: upload only what changed since the last upload.

## Sign in

- W1. Sign-in uses a Mobile-based (public) Zoho client with PKCE S256. Client ID `1000.L67SV1H5E5IMX9HN4DCOAWJWH9AXDK` (from `ZOHO_CLIENT_ID`, default built in).
- W2. The browser step is an `ASWebAuthenticationSession` with callback scheme `greenroom`, redirect `greenroom://oauth/zoho`. The app's own `greenroom://` handler ignores the `oauth` host.
- W3. The auth address is `accounts.zoho.com/oauth/v2/auth` with scope, client_id, response_type=code, redirect_uri, access_type=offline, prompt=consent, state, code_challenge, code_challenge_method=S256. A callback whose `state` differs is refused.
- W4. Data centre hosts are never hardcoded: the region is read from the token's `api_domain`, else the callback's `accounts-server`, else `location`. API, upload and download hosts follow from it (us, eu, in, au, jp, ca, cn, sa, ae).
- W5. Scopes: `WorkDrive.users.READ, WorkDrive.team.READ, WorkDrive.files.ALL, ZohoFiles.files.ALL`. Sharing with a person is a files action. If the live permissions call asks for another scope, add it in `ZohoConfig.scopes`.
- W6. Tokens live in the Keychain only (generic password, service "Greenroom Zoho"). Never UserDefaults, a file or a log. The access token is refreshed two minutes before expiry, once however many calls ask (single flight). A refresh Zoho refuses signs the person out; no network keeps the sign-in.
- W7. The client secret (if Zoho needs one for the token exchange) is injected at build time: `Config/Secrets.xcconfig` (gitignored; template `Config/Secrets.example.xcconfig`) sets `ZOHO_CLIENT_SECRET`; a build phase writes `Contents/Resources/ZohoOAuth.plist`; the app reads it at run time. An empty value sends no `client_secret`. A missing file never fails a build or `scripts/check.sh`. A release must be built where `Config/Secrets.xcconfig` exists (the main checkout, next to `scripts/release.sh`); a worktree needs a copy.
- W8. Sign out revokes the refresh token (`POST {accounts-server}/oauth/v2/token/revoke?token=`) and clears the Keychain item.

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
- W21. The sheet: sign-in state (Sign in with Zoho when needed), People (emails separated by commas, semicolons, spaces or new lines; bad ones are named), Can view or Can edit, an optional note, what is included with a size estimate and the two switches (W12), Share. Amber "Leaves this Mac" (DESIGN.md).
- W22. The upload runs in the background, one at a time. Its state is saved in `Application Support/Greenroom/Sharing/shares.json` (atomic) after every file, so it carries on after a restart: at launch an open job is resumed when signed in.
- W23. The Mac is kept awake while it runs (`StayAwake.Hold.shareUpload`, "Greenroom is uploading a shared session").
- W24. An upload waits while a recording runs (a take has priority) and says so on the pill.
- W25. A calm pill at the bottom of the window (`SharePill`, like `SaveProgressPill`): "Sharing <name> - 37%", a bar, Cancel. A notification says when it is done.
- W26. After sharing the card says "Shared with 2 people - Updated 3 min ago". "Update share" appears when local files differ (or a job was left open); "Add people..." shares again; "Stop sharing" removes the people's access, trashes the WorkDrive folder and forgets the record. Copies others already downloaded stay with them.
- W27. Each file is retried with a growing wait (2, 4, 8 ... up to 60 s, five tries) for network, rate-limit and Zoho server trouble. A name clash (409) from an earlier, interrupted run puts a new top version over the file. Storage full, signed out, admin block, too big stop the job with a plain line; the record keeps what is done.

## Plain words for problems

- W30. `ShareProblem` has one sentence per case and one mapping from an HTTP status, a Zoho error id or a URL error: admin block ("Your Zoho admin hasn't allowed Greenroom yet. Ask them to allow it, then try again."), signed out, no network, storage full (team or My Folders), too big for the edition, share gone or access removed, name exists, plan suspended, slow down, virus, Zoho trouble.
- W31. The admin block is recognised by its words in the callback (`error`, `error_description`), in a token answer, or in an API error. When the sign-in window is closed with no answer (the admin page has no way back), a line under the button says what that page may mean.
- W32. UI strings have no em dashes.
- W33. No error message ever contains a token or the secret.

## Shared

- W40. A sidebar item "Shared with me" (section "Shared", under Library) shows the Shared page in the Sessions page's place.
- W41. The list comes from `GET users/{team_member_id}/incomingfolders` (and `incomingfiles`). A folder is a row only when it holds a readable `greenroom-share.json`. Each row: title, who shared, when, length, size, state.
- W42. States: In WorkDrive (not downloaded), Downloading N%, Ready, Updated (the sender's manifest `updated` is newer than the one downloaded), failure line. A download whose share has gone stays as Ready with "No longer shared with you".
- W43. Refresh on open, every five minutes while the page is on screen, and on the Refresh button.
- W44. Open downloads into `~/Documents/Greenroom/Shared/<title> (from <name>)/` (a number is added if taken), small files first, each into a `.part` file that resumes (Range). A server that ignores Range restarts that file. Sizes are checked; a wrong size is deleted and reported. Paths from a manifest that are absolute or climb out are ignored. Then the session opens in Watch like any session (the Sessions scan reads `Shared/*`).
- W45. A hidden `.greenroom-shared.json` in the folder remembers the hash each file came down with; an update downloads only files whose hash differs. The current edit document's media paths are rewritten to this Mac (`localize`). Edits made here stay here, in the local copy only.
- W46. "Remove from Shared" hides the row. Nothing is deleted in WorkDrive or on the Mac.
- W47. Not built: "Send back" (share the local copy to the sender). It needs only `ShareEngine` with the sender as recipient; next step.

## Architecture

- W50. `WorkDriveClient` (protocol) with `LiveWorkDriveClient` (URLSession) and the test `FakeWorkDriveClient`. Pure decisions in `ZohoRules`, `ShareProblem`, `ShareManifestRules`, `ShareStateRules` (Foundation and CryptoKit only). `ShareEngine` (sharer) and `ShareReceiver` (receiver) have no UI. `ShareController` is the one app-side owner; views are thin.
- W51. Sharing touches the Keychain only when first used, not at launch, except to resume a job that was left open.

## Settings and developer test

- W60. Settings > WorkDrive: signed-in name, email, data centre; Sign out (revokes); the admin-block message when it applies.
- W61. DEBUG only: "Test WorkDrive" in the same tab signs in, lists the user, creates a test folder, uploads a made-up file and a new top version, lists, downloads (with and without Range), reads shared-with-me and permissions, and trashes the folder. Never uses a recording. It does not ship.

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
| `GET users/{tm}/incomingfolders`, `incomingfiles` | team-member-files.json, get-files-in-shared-with-me |
| `GET files/{id}/permissions` | files-folders.json |
| `PATCH files/{id}` with status 51 (trash) and 61 (delete) | files-folders.json |

UNVERIFIED (best guess, one place to fix):

| Call | What is guessed |
| --- | --- |
| `POST permissions` to share with an email | body `{data:{type:"permissions",attributes:{resource_id, shared_type:"personal", email_id, role_id, message, send_notification_mail}}}`; attribute names from the Permissions schema in files-folders.json, the endpoint and body are from memory |
| Role ids in `WorkDriveRoles` | viewer "7", editor "6" are guesses |
| `DELETE permissions/{permissionid}` | guess |
| Which attribute says when a folder was shared | `shared_time_in_millisecond`, else `shared_time_in_millis`, else `status_change_time_in_millisecond`; the list is sortable by `shared_time` so one exists |
| Range on the download server | unknown; the code restarts the file when it answers 200 |
| `override-name-exist` as the form field name for a top version | from the upload-file doc; stream upload header `x-override-name-exist` likewise |
| What the stream upload answers | the code finds the file by name afterwards |
| Admin-block wording in API answers | matched on the words "restricted", "administrator"; the real text is not known until the admin approves |

## Next steps

Send back to the sender (W47); chunked resume inside a file once Zoho documents the chunk call; a "who has it" list from `files/{id}/permissions` in the card.
