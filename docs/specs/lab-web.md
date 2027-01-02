# Greenroom Lab on the web

Approved by the owner 2026-12-31. Replaces the build order and the tables of [lab-cloud.md](lab-cloud.md) for this first version. The owner: Lab is an add-on only a few people
use, so its cloud stays clean and separate. Lab shares two things with Greenroom: the account (sign-in, devices) and its connections (WorkDrive). All else is Lab's own.

Rules for everyone: Greenroom's sessions, pages and Mac app behave exactly as before. Nothing is deployed and nothing is sent to Production without the owner's go.
Debug builds talk to Development. Greenroom's tables get no new
column, row or value from Lab, and Greenroom's lists never show a Lab recording.

## LW1. Its own tables, app and address
- A second AppSail app, `greenroom-lab` (`server/lab`, see its README), in the same Catalyst project: the same Data Store and accounts, its own address, code and limits. The
  owner, later the same day: Lab gets its own web app, so Greenroom's gains no Lab page, link or route.
- Lab's own tables. Four mirror Greenroom's library, with the same columns: `LabSession` (LibSession), `LabPackage` (LibPackage), `LabAccess` (LibAccess), `LabGrant`
  (LibGrant). The others: `LabUploadPermission` (CR40), the labs' seven ([lab-admin.md](lab-admin.md) LA1 and LA7) and the four of live sessions (`server/lab/API-live.md`). The
  columns are listed in `server/lab/README.md` and `API-live.md`. While one is missing, Development keeps its rows in memory.
- No duplicated source: Greenroom's modules Lab needs stay in `server/questions/appsail` and `server/lab/build.sh` copies them in. One adapter (`lab-lib.js`) wraps `lib` and maps
  the four names; any other `Lib*` table reads as empty and refuses a write; account tables pass through. Where a shared module has an address or word fixed, it takes a parameter
  whose default is today's value. `library.js` is not edited.
- A signed address made for Lab never works on a Greenroom route, nor the other way.
- WorkDrive: the top folder is `Greenroom Lab`, beside `Greenroom`, never inside it. The WorkDrive connection is made on Greenroom's address (Zoho's redirect is registered there)
  and Lab reads it with the same key. A Mac is linked on Greenroom's address too; Lab accepts its token.
- What Greenroom's app does for Lab: `X-Greenroom-Lab` skips the minimum Mac version on `/api/account/` and `/api/workdrive/`. Nothing else.
- Removing Lab = `server/lab`, its app and its `Lab*` tables. Greenroom stays whole.
- A Lab recording has no room, crew list, questions, YouTube upload or Greenroom editing. Its sections are Lab's own (LW9).
- Lab on the web is only for people whose email domain is in `LAB_EMAIL_DOMAINS` (`lab-who.js`; owner, 2026-12-31): uploading, watching, being shared with, and the labs features of the next
  step. Others get 403 `labs_domain`; sharing with another domain gets 400 `share_domain`. No setting: nobody.

## LW2. Sign-in and connectors (Lab Mac app)
- A device link at Lab's own server (`/api/account/link`, `/app/link`, the same routes and answers as Greenroom's): the browser opens, the person approves, Lab is signed in. While Lab's server has no address (Release today) the link is Greenroom's. The token is from the same table, so it is good at both, and someone signed in stays signed in. The app says "Sign in" and "Greenroom Lab". Lab is its own device in the account's list and keeps its
  own token in the Keychain under Lab's own service name. It never reads Greenroom's token.
- Connectors are the account's. Only WorkDrive is used by Lab, and has Connect. YouTube and Zoom are hidden in Lab, website and Mac app (owner, 2027-01-02: "hide them, but we may need them in the future"): one list of shown connectors decides it, and reading their state stays in the code. They stay connected in Greenroom.
- Signed out, Lab works exactly as before. What is on this Mac works without a sign-in; the lab, its laptops and Admin need one (LW10).

## LW3. Upload
- From the Lab Mac app, upload is a press, never automatic. The size is shown first. A web session's recording is different: the laptop uploads it to its host's WorkDrive
  by itself, with the permission the host gave (CR40; `server/lab/API-live.md` "Uploading").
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
A web session's recording gets its `notes.jsonl` from the server at `finish`, not from the laptop (CR16): the crew's notes of that laptop and take (CR17), no chat, each with `author` (the name shown in the session), `laptop`, `tester` and `timedFrom: "Take N"`. Details in `server/lab/API-live.md`, "Uploading".
A device's `sound` (the same `{path, offset}` shape) is listed only when that sound is not already inside its screen MP4, so a page can never play it twice, and before a layer's first picture its web copy is black.
`controlRoom` has the same `{path, offset}` shape as `mic`. `offset` = seconds after the take's zero at which the file starts (may be negative).

## LW5. Server
- Lab's Mac app calls Lab's address for `/api/lab/`, `/api/labs/` and the sign-in routes (`/api/account/link`, `link/<code>`, `me`, `devices/current/revoke`), and Greenroom's for `/api/workdrive/` and `/api/account/connections` (and for sign-in too while Lab has no address). It sends `X-Greenroom-Lab: <version>` and no Greenroom version.
- 401 only for a missing, revoked or unknown token; a sign-in check that fails is 503; no permission is 403, or 404 for a recording the person may not see.
- Under `/api/lab/`, with the same requests and answers as their `/api/library/` twins: `sessions` (list, `?trashed=1`), `sessions/<id>` (detail, rename, trash, restore, delete now),
  `sessions/<id>/share`, `unshare`, `package/*` (begin, progress, commit, cancel, fail, access), `preview`, `preview/stream`, `thumb`, and `packages`. Trash is kept 30 days, then Lab's
  own scheduled purge (`POST /api/internal/lab-purge`, which also settles WorkDrive edit grants) clears it. A recording in Recently deleted answers an upload or an invitation with
  409 `{code: "trashed"}`, and `packages` leaves it out.
- The list and the detail also say `length`, the laptop's `device` and `sections`, and `upload` while there is nothing to play; the list has `waiting`, the
  recordings still on a laptop (`server/lab/API-live.md` "The list of recordings").
- `GET /api/lab/sessions/<id>/view`: `{takes, notes, canEdit}`: `lab-web.json` with every media path replaced by `{url, type, offset?}` (signed
  `preview/stream` addresses, same life and checks as today) and every data path by `{url}` for the file route below.
- `GET /api/lab/sessions/<id>/file?path=`: one JSON or JSONL file named by `lab-web.json`, at most 25 MB, streamed from the owner's WorkDrive.
- Audio: the signed address gets kind `a` (`.m4a`), only for files `lab-web.json` names. Lab's many media at once must not use up a person's Greenroom stream limit: own app, own counter, own cap.

## LW6. Who sees what
- **Sharing is Greenroom's, unchanged:** invite by email, Can view or Can edit, the invitation email, Copy link, change access, stop sharing, from the web page and from Lab.
- Clicks, keys, page data and activity (`pointer`, `events`, `web`, `activity`) go to the owner and Can edit people only. For Can view they are left out of the `view` answer, refused by
  `file`, and left out of `package/access` (the download of the package). `gaze`, `screens`, `newbie`, transcript, notes and the log stay visible to everyone the session is shared with,
  after the server has removed typed or clicked detail from the log if it holds any.

## LW7. The Lab pages
On Lab's address: `/` is Today or the person's labs, `/recordings/` lists recordings (mine and shared with me), `/deleted/` my Recently deleted, `/session/?id=` is the recording
page (LW8), `/request/`, `/new/` and `/admin/` are the labs pages ([lab-admin.md](lab-admin.md) LA6), `/live/` starts and runs a session (`API-live.md`). Invitation emails,
Copy link and the Mac's "Open on the web" lead to the recording page. Sign-in is on Lab's address too.

## LW8. The recording page (screens 11 to 11g approved 2026-12-31)
Drawings: `.context/lab-admin-look/s11*.html` and `png/11*.png`. It replaces the plain `/session/` page.

- **View-only people see heatmaps** (the owner's decision, 2026-12-31; the drawing 11d hid them). They get the tabs Notes, Transcript and Heatmap, with clicks, pointer and gaze.
  Activity stays with the owner and Can edit people: no key, no clicked thing's name, no page address, no page problem reaches a view-only person, in any answer. LW6 stands for the raw files.
- **`GET /api/lab/sessions/<id>/heat?take=<no>&device=<index>`**, for everyone who may view. The server reads the raw files and answers only:
  `{v: 1, places: [{id, name, spans: [[fromMs, toMs]], stillMs, clicks}], clicks: [[ms, x, y]], pointer: [[ms, x, y, weight]], inputOff}`.
  `x` and `y` are 0..1 of the screen picture, 3 decimals. `ms` is from the take's zero. `name` is the page's title as the app already cleans it, or "Page 2" without one; never an address.
  `places` is empty when no website was recorded: the map is then for the whole take. A click with no position is left out. At most 20 000 pointer points (thinned evenly).
  Gaze keeps coming from its own file, which everyone may already read. The answer is `private, no-store`.
- **Tasks:** a device in a take of `lab-web.json` may have `tasks: [{"name": "...", "n": 1, "from": 12.4, "to": 80.1}]` (seconds from the take's zero, in order, not overlapping). Each tester has
  their own times (owner, 2026-12-31). `view` passes them on with the device; the page shows those of the device being watched. Without them the Tasks row is not drawn.
- Everything else on the page comes from `view` and `file` as they are. What a recording does not have is not shown: no empty row, no dead tab.
- Only what is really known is said. Without an upload percentage the "Still uploading" page says "Still uploading", with no number.

## LW9. Sections in recordings of real people (owner, 2026-12-31; replaces the task list approved earlier that day)
Nothing is prepared and nothing is switched on: a host adds a section while recording, and names it for the task. Who never adds one sees one quiet button and no more.
- **No list anywhere before a recording**: not in the Lab app, not on the web's start page. No Start task, Next task or End task, no order, no template for the next tester.
- **Add section** is there only while a laptop records. One press begins a section at that moment and opens its name for typing; the time is the press, not when the name is finished. Return or clicking away keeps the name, an empty one is "Section 1", "Section 2".
- A section runs until the next one begins or the recording stops. What comes before the first belongs to none. There is no button to end one.
- The current section's name and time show beside the button, outside the tester's picture. A press on the name renames it. Its menu lists this recording's sections: rename, or remove (asks first; the time then belongs to the section before it, or to none).
- Pause freezes the time. A new recording begins with no sections.
- Several laptops: each recording has its own sections. When more than one records, the button adds to the one being looked at, and its menu has "Add to all recordings".
- Host and Operator add and change them; a Moderator sees them. The tester never does. Names are never logged outside the recording's own files.
- **Stored as before** (LW8 "Tasks": `name`, `n`, `from`, `to`), so uploads, the server and older recordings keep working; `n` is the section's number. On screen the word is "Section": the Mac player and the web page say "Sections" for the row.
- Shortcut: ⌘↩ adds a section.

## LW10. Lab's own sign-in and first screen (owner, 2027-01-01)
- The Mac app signs in on a page of Lab's own server, with Lab's name. Nothing on the way leads to Greenroom's rooms. The account behind it is the same one.
- The Machines page with no machine yet, and the laptop's set-up from install to joined, are redrawn and shown to the owner before they are built.
- The whole Mac app is redrawn with it (owner, 2027-01-01: it needs visual rethinking). **Machines** becomes **Laptops**, **Sessions** becomes **Recordings**.
- **Recordings** is one list of a person's recordings wherever they are: in WorkDrive (the normal case, no badge), on the laptop and waiting or uploading, or only on this Mac (older ones, This Mac, and laptops paired directly). One in WorkDrive plays from there, without a full download.
  - A recording both on this Mac and in WorkDrive is one row, and plays from this Mac. A percentage is shown only when it is known.
  - One still on its way shows its sections; crew notes appear with the upload.
  - Delete says from where: "Move to Trash on This Mac" and "Delete from WorkDrive" are separate: the first has Undo, the second asks first. WorkDrive keeps it in Recently deleted for 30 days.
  - A streamed recording is read in ranges and held in memory. Its signed addresses are never given to the player, logged or stored.
- **No "Add machine" in the Mac app (owner, 2027-01-01).** Laptops are added by a lab's owner or admins, in Admin, by the code the laptop shows. Every laptop belongs to a lab. Laptops paired directly before keep working; no new ones are paired that way once this is built.
- **Admin in the Mac app**, for a lab's owner and admins only: the same as the web panel (Requests, Calendar, Laptops, People, History) over the same routes of `lab-admin.md`, drawn for the Mac. Hosts book and ask for laptops in the app too. The server decides who may do what, as on the web.
- **Approved (owner, 2027-01-01): build the screens as drawn, with these choices.**
  - Laptops opens with your own booking on top, the lab's laptops below (layout A).
  - A lab laptop's screen can be seen only during your own booking. A free one shows as free, with Book: no live picture and no Open.
  - People without access see the lab's laptops: names, and free or in use. Never who is using them.
  - Two laptops in one session share one window, switched at the top.
  - Joining or leaving a lab from the laptop's own set-up window asks for an administrator's password.

## LW12. The player and the way of a recording after the session (drawings approved by the owner, 2027-01-02)
Drawings: `.context/player-look/1-notes.png` to `6-recordings.png`. It changes LW8 where they differ. The Mac app gets the same after the website (CR41, LA14).

- **The picture.** No dark frame: the video has its own shape and lies on the page, with a thin line around it. Nothing of the page looks like part of the video.
- **The camera** is over the video's corner, can be dragged, and "Hide camera" / "Show camera" works at all times, with a heatmap too. Without a camera video there is no button.
- **Heatmap.** The tab lists Clicks, Pointer and Gaze (Experimental), always all three. One with nothing in it cannot be chosen and says why: "No clicks were recorded", "The pointer was not recorded", "Eyes were not calibrated", or "Gaze is not worked out for recordings made on the web yet" when there is a calibration and no gaze file.
  The map lies over the video while it plays, never over a still. Two choices: **Live** (builds up to the playhead) and **Whole recording**. "Turn off" takes the map away; opening a recording never turns one on by itself. Save picture saves the frame on screen. The pages of a website test stay as in LW8.
- **Notes** is always the first tab. Empty: "No notes yet. Notes written during the session show here, and you can add more now." (view-only: "No notes yet.").
  The owner and people with Can edit add a note at the current time; each may delete their own, the owner any, after a question. View-only people read. Notes are on the timeline.
  Notes written later are kept in the recording's `notes.jsonl` in WorkDrive, in the same format, written by the server, one writer at a time, and never lose the ones already there.
- **After End session** every recording is a row with its state, and the page renews itself: "Getting ready on Lab-01. The upload starts by itself.", "Uploading 64%" with a bar (time left only when it can be said honestly), "Lab-03 is offline. Last heard at 15:58. Wake it and it carries on from 31%.", what the host must do (connect WorkDrive, allow uploads), "In WorkDrive" with Watch. "You can leave this page. The laptops keep uploading, and Recordings shows how far they are."
- **Recordings** shows the same rows with the same words from the moment a recording stops, before its first byte is sent, and renews itself while one is on its way and the page is looked at. A row turns into a playable one by itself.
- Offline is the laptop's own last check-in (CR42, 30 s in a session; outside one it checks in every minute, so offline is said after 3 minutes, or at once when it said it was going to sleep, LA12). Who has no right to see the laptop's state sees only "Waiting to upload".
- **Later the same day:** the finished recording's Heatmap tab follows CR47: switches for Clicks, Pointer and Gaze in any mix, the same colours and key as in a live session, instead of one at a time. Built together with the side panel, for both.

## LW13. The Mac app updates itself (owner, 2027-01-02)

- Sparkle in the Lab app, as in Greenroom, but all its own: feed `docs/lab/appcast.xml`, releases tagged `lab-app-v<version>`, and its own EdDSA key in the Keychain under its own account name. Never Greenroom's key, feed, tags or `scripts/release.sh`. Neither app can offer or install the other's update.
- It looks once a day and from "Check for Updates…" in the app menu. A new version shows as a small card in Lab's window (Lab's own look, no macOS dialog): what is new, Update and restart, Later.
- Never during a session, a recording or an upload: the card waits, and Update and restart is not offered until they are over.
- A version the server no longer works with says "Update Greenroom Lab to go on" instead of failing oddly. The website and the app are released together (lab-same.md).
- Development builds and the copy run from the build folder never look for updates.
- `Lab/scripts/release-app.sh`: build, check the signature, zip, sign, feed, release, each only after the owner's go. The key is made with the owner present, with a copy kept offline, together with LA16's.
- Built after CR46 and CR47 in the Mac app, before anybody but the owner gets the app.
- As built: the code is `Lab/App/AppUpdate/`. The server refuses an old app only when `MIN_LAB_APP_VERSION` is set (426 `lab_update_required`, by the app's `x-greenroom-lab` version). The feed is `https://sibhimanyu.github.io/greenroom/lab/appcast.xml`. While `SUPublicEDKey` in `Lab/App/Info.plist` is empty the app never looks; the release script reads the private key from `~/.greenroom-lab-sparkle-ed25519` (exported from the Keychain account `greenroom-lab`).
