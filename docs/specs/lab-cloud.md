# Greenroom Lab in the cloud: plan

**Replaced by [lab-web.md](lab-web.md).** What was built differs from this plan (tables, routes, addresses). Kept for the history only.

Plan only, not built. Written 2026-12-22. Phase 2 of [lab.md](lab.md). Lab Phase 1 stays local-only until this ships.

Decisions by the owner (2026-12-22):

- Lab media and raw files live in the owner's **WorkDrive**, like Greenroom recordings.
- **No consent logic** in Greenroom or Lab. Tester consent is handled outside the product.
- Lab data goes in **its own tables and routes**, so it cannot disturb Greenroom's.

## Terms

**A study** is one test project (one product, one goal, one task list), run over many sessions. **A tester** is a person using a lab device in a session. **An observer** is a signed-in person in the control room. **Raw files** are the per-take media and logs Lab already writes to disk (layers, voices, `.lab.json`, the per-device click-and-key files, `notes.jsonl`). **Rows** are Catalyst Data Store records.

## Depends on

Lab cloud builds on Greenroom cloud pieces that are still being designed. It ships after them, and reuses them unchanged:

- Greenroom sign-in and accounts (Zoho and Google).
- The cloud session library ("one truth"): every session is a row in the account from its start; the Mac is a working copy.
- The WorkDrive connection held on the server ("Connections"), and the upload path to the owner's WorkDrive.
- The per-session invite list and its roles (Can view, Can edit), Recently deleted, and Delete everywhere.

If any of these change shape, this plan follows them. Nothing here asks them to change, apart from LC2.

## Principles

- **LC1.** Share the spine, separate the rest. Lab reuses the account, sign-in, the session list, sharing and WorkDrive. Everything Lab-specific lives in tables named `Lab*`, in its own Catalyst function module, under `/api/lab/*`.
- **LC2.** The only change to Greenroom's data is one new value for the session kind: `lab`. That is what puts Lab sessions in the same library, with the same sharing and the same session link.
- **LC3.** Lab tables point at Greenroom's session row (`session_id`). Greenroom tables never point at Lab tables. Deleting the Lab module leaves Greenroom whole.
- **LC4.** Lab cloud is switched on per account (a flag on the account). Off, the Lab app keeps working locally and the web app shows nothing Lab-specific.
- **LC5.** Rows hold what is listed, searched or compared. High-volume data stays in files. Every mark point, every click and key, and full transcripts are files in WorkDrive, loaded when someone opens the player.

## What goes where

| Data | Where | Why |
|---|---|---|
| Session (name, date, kind `lab`, owner, invite list) | Greenroom session row | Same library and sharing (LC2) |
| Study, tasks, testers, devices in a session | `Lab*` rows | Listed and compared |
| Key moments: task start and end, take control start and end, talk-back, notes, device lost | `LabEvent` rows | Timelines and cross-session stats |
| Observer findings | `LabFinding` rows | The report |
| Transcript segments | `LabTranscriptSegment` rows | Search across sessions |
| Screen and camera layers, voices | WorkDrive files | Large media |
| Full event log (`.lab.json`, stroke-level marks) | WorkDrive file | Tens of thousands of lines an hour |
| Clicks and keys per device | WorkDrive file, restricted (LC14) | High volume, sensitive |
| `notes.jsonl`, full transcript | WorkDrive files | The source the rows were made from |

## Data model

All tables are new. Every row has Catalyst's `ROWID` plus a client-made `uid` (a UUID the Lab Mac creates), so a retried upload never makes a duplicate (LC9).

**LabStudy:** `uid`, `account_id`, `title`, `product`, `goal`, `created_by`, `created_at`, `archived`.

**LabTask:** `uid`, `study_uid`, `order`, `title`, `instructions`, `success_criteria`.

**LabTester:** `uid`, `study_uid`, `label` (a pseudonym such as "Tester 3"; no real name needed), `notes`.

**LabSession:** `uid`, `session_id` (Greenroom's row), `study_uid`, `takes`, `duration_ms`, `workdrive_folder_id`, `upload_state` (`uploading`, `complete`, `partial`).

**LabSessionDevice:** `uid`, `lab_session_uid`, `tester_uid`, `device_name`, `os`, `files` (JSON: per take, the WorkDrive file ids of its screen, camera and mic files and its click-and-key file).

**LabEvent:** `uid`, `lab_session_uid`, `take_no`, `take_ms`, `kind`, `device_uid` (or empty), `actor` (`observer` or `tester`), `observer_email`, `payload` (small JSON). Kinds are the important subset of the local event log: `task.start`, `task.end`, `control.start`, `control.end`, `talk.start`, `talk.end`, `note`, `device.connected`, `device.lost`. Mark strokes and control clicks stay in the file (LC5).

**LabFinding:** `uid`, `lab_session_uid`, `task_uid`, `take_no`, `take_ms`, `device_uid`, `severity` (`blocker`, `major`, `minor`, `idea`), `text`, `author_email`, `created_at`, `edited_at`.

**LabTranscriptSegment:** `uid`, `lab_session_uid`, `take_no`, `start_ms`, `end_ms`, `speaker` (a device's tester, or `control room`), `text`.

`(take_no, take_ms)` is the same time key Greenroom's own timed items use, so the web player can line Lab rows up with Greenroom's time maps.

## WorkDrive layout

Inside the owner's Greenroom folder, beside Greenroom sessions:

```
Greenroom/
  Lab/
    <Study title>/
      <Session name> <date>/
        session.json, lab-session.json
        Take 1 layers/<Device>/screen.mp4, camera.mov, layers.json
        Take 1 voices/<Device> mic.m4a, Control room.m4a, voices.json
        Take 1.lab.json
        Take 1.<Device>.events.json
        notes.jsonl
        transcript.json
```

The same names the Lab Mac writes locally, so a downloaded folder opens in the Lab app as is.

## Flows

**Upload (Lab Mac).**

- **LC6.** When a take stops and its files are final, the Lab Mac first writes the rows (LabSession, LabSessionDevice, LabEvent, LabFinding) through `/api/lab/*`, then uploads the files to WorkDrive through the existing upload path.
- **LC7.** Uploads resume after a quit or a lost network. `upload_state` shows `uploading` until every file is in.
- **LC8.** Live during a session, only `LabEvent` rows and notes go up, so a remote viewer can follow the timeline. Media goes up after the take.
- **LC9.** Every write is idempotent by `uid`. A retry updates the row; it never adds a second one.

**Transcripts.**

- **LC10.** Transcribed on the Lab Mac with Greenroom's existing on-device transcription (the Screenroom pipeline), once per voice file: each tester's mic and the control room. Uploaded as `transcript.json` plus `LabTranscriptSegment` rows. No audio is sent to a cloud transcription service.

**Viewing (web app).**

- **LC11.** A session of kind `lab` opens a Lab layout of the session page: the devices' layers playing in sync with their voices, the task timeline, take control and talk-back marks, notes, the transcript and findings, all seekable. Media streams from WorkDrive through the server, the same relay Greenroom uses for viewers.
- **LC12.** A Studies view per account: the studies, their sessions, and per task across testers: time taken, success or not (from `task.end`), and the findings. Findings export as a report (CSV and a printable page).
- **LC13.** Can edit people add and edit findings and task outcomes on the web. Media is never edited on the web.

**Access.**

- **LC14.** Sharing is the session's invite list, unchanged. The one Lab rule: click-and-key files are visible to the owner and Can edit people only, never to Can view. The keystrokes may hold personal text.
- **LC15.** Delete works as in Greenroom: Delete everywhere, with 30 days in Recently deleted. It removes the Lab rows and the WorkDrive folder with the session.

## API (new, `/api/lab/*`)

All need a signed-in user. Each checks the session's invite list through Greenroom's existing check.

| Route | Does |
|---|---|
| `POST /api/lab/studies`, `GET`, `PATCH` | Studies, with tasks and testers |
| `PUT /api/lab/sessions/:uid` | Creates or updates a LabSession and its devices |
| `POST /api/lab/sessions/:uid/events` | A batch of LabEvent rows (idempotent) |
| `PUT /api/lab/findings/:uid`, `DELETE` | Findings |
| `POST /api/lab/sessions/:uid/transcript` | A batch of transcript segments |
| `GET /api/lab/sessions/:uid` | Everything the Lab session page needs, with file ids |
| `GET /api/lab/studies/:uid/summary` | The per-task comparison for the Studies view |

## Size

Four devices, each with a screen and a camera layer at about 4.5 Mbit/s, is about 36 Mbit/s, so roughly **16 GB per hour of session**, plus voices. That lands in the owner's WorkDrive. The web player must stream, never download whole files. The Lab app should show the size before upload, and offer "Upload screens only" for long sessions.

## Isolation and rollback

- **Separate code.** Own Catalyst function module, own tables, own routes. No Greenroom function is edited except to accept `kind: lab` in the session list and to route a Lab session page to the Lab layout.
- **Switched off by default.** The account flag (LC4) defaults to off. Turning it off hides Lab on the web and stops uploads. Rows and files stay.
- **Removable.** Dropping the `Lab*` tables and the module removes Lab cloud. Greenroom sessions are untouched (LC3).
- **Nothing in `server/` changes until this plan is approved for building.**

## Build order (when approved)

1. **C1:** the account flag, the session kind `lab`, the `Lab*` tables on Development, the routes with tests.
2. **C2:** Lab Mac sign-in with the Greenroom account, and row upload after each take (no media yet).
3. **C3:** media and raw file upload to WorkDrive, resumable, with the size check.
4. **C4:** on-device transcripts and their upload.
5. **C5:** the web Lab session page.
6. **C6:** the Studies view and the findings report.
7. **C7:** live event upload for remote viewers.

## Open questions

- **Retention:** keep Lab sessions until deleted like Greenroom's, or auto-delete click-and-key files after a set time?
- **Studies on the Mac:** are studies and tasks created in the Lab app, the web app, or both? Both is assumed here.
- **Size:** is the owner's WorkDrive quota enough for about 16 GB per session hour, or should cameras be uploaded at a lower bitrate copy?
