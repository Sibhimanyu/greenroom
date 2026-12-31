# Background jobs and the Activity centre

Owner request (2026-12-18): "All uploading, saving, rendering should be able to run in the background, and progress should show in the menu popout and notifications promptly."

Code: `App/Jobs/` (`JobRules.swift` pure and tested, `JobCenter.swift`, `JobViews.swift`, `JobLive.swift`). Tests: `Tests/JobRulesTests.swift`. Render: `scripts/render/jobs.sh`.

| ID | Requirement | Status |
|---|---|---|
| J1 | One `JobCenter` (main-actor, observable) holds every long job: id, kind, title (session name), progress 0 to 1, bytes and time left when known, state (queued, running, paused, failed, done), and the actions the job supports (Pause, Resume, Cancel, Try again, Open, Show in Finder). | Done |
| J2 | Registered kinds: cloud upload (Save to cloud, Share, Update), download (shared and Open in editor), version upload, YouTube upload, export (render), the shared video made after a save (`sharedVideo`, the render lane; can be held while recording; workdrive-sharing.md SV1 to SV12). | Done |
| J3 | A job belongs to its engine, not to a window: closing a sheet, leaving the page or closing the main window does not stop it. Quitting with jobs running asks "2 jobs still running. Quit anyway?" (one question, also covering an export). | Done |
| J4 | Cloud uploads resume file by file after a network drop (engine retries with backoff, then the row says why and tries again by itself when the Mac is back online, up to 3 times) and after an app restart (the share record stays open, queued uploads included). A YouTube upload or an export does not survive a restart; the quit question says so. | Done, except mid-file resume (a half-sent big file starts that file again) |
| J5 | Menu bar popout: an "Activity" section at the top while anything is active or failed, one compact row per job (icon, name, progress bar, % and time left, pause or cancel), at most 4 rows then "and N more"; "Recently finished" (last 5, Open and Show in Finder). The menu bar mark gets a thin progress line while jobs run. | Done |
| J6 | The Activity button in the main window toolbar says what is happening in words beside the job's own icon ("Uploading 69%", "Exporting 40%", "2 running · 50%", "Waiting", "Didn’t finish" with a triangle) and is a tick once all is done; it opens the same list. Shown only while there is something to show. It is the only progress outside the page that started the job: nothing floats over the content (owner, 2026-12-22; the up-and-down arrows read as Sort, and the bottom bars covered the page's own buttons). `JobActivityRules.buttonLook`. | Done |
| J7 | Notifications: one per job, grouped by session, with Open and Show in Finder (done) or Try again (failed); respects Focus and the system's settings (active level, asked on the first one). While Greenroom is in front on that session's page an in-app toast replaces the banner. Quiet version uploads never notify. | Done |
| J8 | Queue policy: one big upload at a time per destination (WorkDrive up, WorkDrive down, YouTube), renders one at a time, small version uploads run at once beside a big upload and are listed ahead of waiting big ones. A paused job keeps its place. | Done |
| J9 | Pure rules in `JobRules.swift`: `JobQueueRules`, `JobTextRules`, `JobRate`, `JobActivityRules`, `JobNotificationRules`, `JobRetryRules`, `JobQuitRules`, `JobHistoryRules`. | Done |

## Behaviour notes

- Pause on a cloud upload takes effect between files (the engine checks before each); the row says "Pausing after this file". Recording still pauses uploads by itself ("Waiting for the recording to finish").
- Cancel on a YouTube upload is not offered (the uploader has no cancel).
- The finished list (last 5) is kept in `Application Support/Greenroom/Jobs/recent.json`; running jobs are not kept there.
- A job whose failure is the network stays quiet while the Mac is offline and tries again when it returns; after 3 tries it speaks and waits for Try again.
- No "leaves this Mac" marker anywhere (DESIGN.md, 2026-12-18). Failures use amber text (`Brand.netText`) and glyph (`Brand.net`).

## Untested

Nothing here was run in the real app (no launch, by instruction). Built and unit-tested only; the list is rendered off screen. Not checked live: banner buttons, the menu panel's live rows, the toolbar button, resuming after a real network drop.
