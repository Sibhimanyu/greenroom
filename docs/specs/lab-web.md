# Greenroom Lab on the web

Approved by the owner 2026-12-31. Replaces the build order and the `Lab*` tables of [lab-cloud.md](lab-cloud.md) for this first version: no new tables. Lab uses Greenroom's
account, connections, library, WorkDrive upload and sharing as they are.

Rules for everyone: Greenroom's sessions, pages and Mac app behave exactly as before. Nothing is deployed and nothing is sent to Production without the owner's go.
Debug builds talk to Development. No new Data Store table or column.

## LW1. The type
- `LibSession.mode` takes one more value, `lab`. Badge and filter word: **Lab**.
- A Lab session has no room, no crew and no questions. Pages never offer it Greenroom editing ("Edit in Greenroom"), YouTube upload or sections.

## LW2. Sign-in and connectors (Lab Mac app)
- Greenroom's device link (`/api/account/link`, `/app/link`): the browser opens, the person approves, Lab is signed in. Lab is its own device in the account's list and keeps its
  own token in the Keychain under Lab's own service name. It never reads Greenroom's token.
- Connectors are the account's. Lab lists WorkDrive, YouTube and Zoom. Only WorkDrive is used by Lab, and has Connect. The others show their state and "Not used by Lab".
- Signed out, Lab works exactly as before. Nothing asks for a sign-in until Upload, Share or the account button is pressed.

## LW3. Upload
- Upload is a press, never automatic. The size is shown first.
- Same route as Greenroom: `POST /api/library/packages` with `mode: "lab"`, `package/begin`, files Mac to WorkDrive, `greenroom-share.json` last, `package/commit`. `ShareEngine` is reused.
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
    "mic": {"path": "Take 1 voices/This Mac mic.m4a", "offset": 0.12}, "sound": {"path": "Take 1 voices/This Mac sound.m4a", "offset": 0.1},
    "data": {"pointer": "...", "events": "...", "web": "...", "gaze": "...", "screens": "...", "activity": "...", "newbie": "..."}}]}],
 "notes": "notes.jsonl"}
```
`controlRoom` has the same `{path, offset}` shape as `mic`. `offset` = seconds after the take's zero at which the file starts (may be negative).

## LW5. Server
- `GET /api/library/sessions/<id>/lab`: 404 `not_lab` for another mode. Else `{takes, notes, canEdit}`: `lab-web.json` with every media path replaced by `{url, type, offset?}` (signed
  `preview/stream` addresses, same life and checks as today) and every data path by `{url}` for the file route below.
- `GET /api/library/sessions/<id>/lab/file?path=`: one JSON or JSONL file named by `lab-web.json`, at most 25 MB, streamed from the owner's WorkDrive.
- Audio: the signed address gets kind `a` (`.m4a`), only for files `lab-web.json` names. Lab's many media at once must not use up a person's Greenroom stream limit: own counter, own cap.

## LW6. Who sees what
- **Sharing is Greenroom's, unchanged:** invite by email, Can view or Can edit, the invitation email, Copy link, change access, stop sharing, from the web page and from Lab.
- Clicks, keys, page data and activity (`pointer`, `events`, `web`, `activity`) go to the owner and Can edit people only. For Can view they are left out of the `/lab` answer, refused by
  `/lab/file`, and left out of `package/access` (the download of the package). `gaze`, `screens`, `newbie`, transcript, notes and the log stay visible to everyone the session is shared with,
  after the server has removed typed or clicked detail from the log if it holds any.

## LW7. The Lab page (built after its design is approved)
Until then a Lab session opens in the normal session page: the screen copy plays, with the Lab badge and sharing.
