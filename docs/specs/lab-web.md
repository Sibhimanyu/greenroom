# Greenroom Lab on the web

Approved by the owner 2026-12-31. Replaces the build order and the tables of [lab-cloud.md](lab-cloud.md) for this first version. The owner: Lab is an add-on only a few people
use, so its cloud stays clean and separate. Lab shares two things with Greenroom: the account (sign-in, devices) and its connections (WorkDrive). All else is Lab's own.

Rules for everyone: Greenroom's sessions, pages and Mac app behave exactly as before. Nothing is deployed and nothing is sent to Production without the owner's go.
Debug builds talk to Development. Greenroom's tables get no new
column, row or value from Lab, and Greenroom's lists never show a Lab recording.

## LW1. Its own tables, code and place
- Same Catalyst project and AppSail service. Four tables of Lab's own, with the columns of the Greenroom table each mirrors: `LabSession` (LibSession), `LabPackage` (LibPackage),
  `LabAccess` (LibAccess), `LabGrant` (LibGrant). Until they exist, Development keeps rows in memory as it does for any missing table.
- One adapter (`appsail/lab-lib.js`) wraps `lib` and maps those four names; any other `Lib*` table reads as empty and refuses a write; account tables pass through. Greenroom's own
  modules (`session-access.js`, `packages.js`, `grants.js`, `cloud-copies.js`, `share-mail.js`) run on it, as second instances. They are parameterised where an address or word is
  fixed, with today's value as the default. `library.js` is not edited.
- Routes live in `appsail/lab.js` under `/api/lab/`. A signed address made for Lab never works on a Greenroom route, nor the other way.
- Web pages live under `/app/lab/`. The Lab entry in the web app's navigation shows only to someone who has, or was sent, a Lab recording.
- WorkDrive: the top folder is `Greenroom Lab`, beside `Greenroom`, never inside it.
- Removing Lab = its module, its pages and its four tables. Greenroom stays whole.
- A Lab recording has no room, crew, questions, sections, YouTube upload or Greenroom editing.

## LW2. Sign-in and connectors (Lab Mac app)
- Greenroom's device link (`/api/account/link`, `/app/link`): the browser opens, the person approves, Lab is signed in. Lab is its own device in the account's list and keeps its
  own token in the Keychain under Lab's own service name. It never reads Greenroom's token.
- Connectors are the account's. Lab lists WorkDrive, YouTube and Zoom. Only WorkDrive is used by Lab, and has Connect. The others show their state and "Not used by Lab".
- Signed out, Lab works exactly as before. Nothing asks for a sign-in until Upload, Share or the account button is pressed.

## LW3. Upload
- Upload is a press, never automatic. The size is shown first.
- The same steps as Greenroom, on Lab's routes: `POST /api/lab/packages`, `/api/lab/sessions/<id>/package/begin`, `progress`, files Mac to WorkDrive, `greenroom-share.json` last, `package/commit`. `ShareEngine` is reused (Lab's own copy).
- Never while a take is recording. Resumes after a quit.

## LW4. What is uploaded
The session folder as it is (so a download opens in Lab), without live `.jsonl` logs (but `notes.jsonl` stays), plus a `web/` folder and `lab-web.json` made for the web:
- `web/Take 1 - <Device>.mp4`: the tester's screen, H.264, at most 1920 wide, `moov` first, with the machine's sound when there is some.
- `web/cameras/Take 1 - <Device>.mp4`: the tester's camera, H.264, at most 1280 wide, no sound. One folder deeper on purpose: the server's "which video plays" rule takes the shallowest.
- `thumbnail.jpg` in the root: a frame of the first screen.
- Every file in `web/` starts at the take's zero (black or silence is padded in), so all of them play on one clock.

`lab-web.json` (paths are relative; a missing thing is left out, never null):
```json
{"v": 1, "takes": [{"no": 1, "name": "Take 1", "seconds": 20.4, "log": "Take 1.lab.json", "transcript": "Take 1.transcript.json", "controlRoom": "Take 1 voices/Control room.m4a",
  "devices": [{"name": "This Mac", "screen": "web/Take 1 - This Mac.mp4", "camera": "web/cameras/Take 1 - This Mac.mp4",
    "mic": {"path": "Take 1 voices/This Mac mic.m4a", "offset": 0.12},
    "data": {"pointer": "...", "events": "...", "web": "...", "gaze": "...", "screens": "...", "activity": "...", "newbie": "..."}}]}],
 "notes": "notes.jsonl"}
```
A device's `sound` (the same `{path, offset}` shape) is listed only when that sound is not already inside its screen MP4, so a page can never play it twice, and before a layer's first picture its web copy is black.
`controlRoom` has the same `{path, offset}` shape as `mic`. `offset` = seconds after the take's zero at which the file starts (may be negative).

## LW5. Server
- Under `/api/lab/`, with the same requests and answers as their `/api/library/` twins: `sessions` (list, `?trashed=1`), `sessions/<id>` (detail, rename, trash, restore, delete now),
  `sessions/<id>/share`, `unshare`, `package/*` (begin, progress, commit, cancel, fail, access), `preview`, `preview/stream`, `thumb`, and `packages`. Trash is kept 30 days, then the
  existing scheduled purge clears it.
- `GET /api/lab/sessions/<id>/view`: `{takes, notes, canEdit}`: `lab-web.json` with every media path replaced by `{url, type, offset?}` (signed
  `preview/stream` addresses, same life and checks as today) and every data path by `{url}` for the file route below.
- `GET /api/lab/sessions/<id>/file?path=`: one JSON or JSONL file named by `lab-web.json`, at most 25 MB, streamed from the owner's WorkDrive.
- Audio: the signed address gets kind `a` (`.m4a`), only for files `lab-web.json` names. Lab's many media at once must not use up a person's Greenroom stream limit: own counter, own cap.

## LW6. Who sees what
- **Sharing is Greenroom's, unchanged:** invite by email, Can view or Can edit, the invitation email, Copy link, change access, stop sharing, from the web page and from Lab.
- Clicks, keys, page data and activity (`pointer`, `events`, `web`, `activity`) go to the owner and Can edit people only. For Can view they are left out of the `view` answer, refused by
  `file`, and left out of `package/access` (the download of the package). `gaze`, `screens`, `newbie`, transcript, notes and the log stay visible to everyone the session is shared with,
  after the server has removed typed or clicked detail from the log if it holds any.

## LW7. The Lab page (built after its design is approved)
Until then `/app/lab/` lists Lab recordings and `/app/lab/session/?id=` is a plain page: the screen plays, with the title, Share (Greenroom's own dialog) and Delete. Invitation emails
and Copy link open that page.
