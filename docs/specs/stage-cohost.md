# Stage co-host: run the console from a browser (owner, 2026-12-15)

Status: plan, not built. Owner's ask: "a co-host type of web portal. Anyone, from desktop or mobile
(separate specialised UI), should be able to do all the controls remotely: everything from the recording
console."

## C1 What a co-host is

- C1.1 A helper who runs a Stage session from a browser: laptop (desktop layout) or phone (its own layout),
  at `greenroom.onslate.in/cohost/`. No app to install, no account.
- C1.2 Works from anywhere. Controls do not need the same Wi-Fi (C3).
- C1.3 The Mac stays the one source of truth. A co-host sends requests; the Mac applies them through the
  same entry point as the console's own buttons (`StageConsoleActions`) and sends the new state back. The
  console and every co-host always show the same thing.
- C1.4 Up to 3 co-hosts at once, alongside the presenter. A co-host never replaces the presenter.

## C2 Joining and safety

- C2.1 The console has "Invite a co-host": a private link and QR, separate from the public audience/presenter
  code. Knowing the audience code can never make someone a co-host.
- C2.2 Opening the link asks for a name, then knocks. The host allows or declines on the Mac (like the
  presenter knock). Allowed co-hosts rejoin after a reload without knocking again.
- C2.3 The console shows who is co-hosting ("Ravi · phone") with Remove. "New link" makes old links dead.
- C2.4 Every co-host action is written to the session log with the co-host's name.
- C2.5 Stop recording and End session ask "Are you sure?" on the co-host's screen too.
- C2.6 Two people pressing at once: the Mac applies requests in arrival order; everyone sees the result.

## C3 How it travels

- C3.1 Controls and state go through our own server (the `greenroom` AppSail app, like the questions and
  presenter knock): the Mac pushes a state snapshot on every change, co-hosts receive it live (SSE) and send
  actions back. Small JSON messages, so it works on mobile data and across any network.
- C3.2 State is sent on change, not on a clock. The record timer is computed on the page from the take's
  start time. Sound levels go at 4 per second at most, only while a co-host is watching.
- C3.3 Preview: a still of the program picture about once a second (small JPEG, through the server), plus the
  slide and layout thumbnails. Smooth live video is a later step (C6), needed only if stills feel too slow.

## C4 What a co-host can do (everything in the console)

| Console area | Co-host |
|---|---|
| Record, Pause/Resume, Stop, End session (with the same keep/confirm asks) | yes |
| Layouts row, own slides (pick, camera on/off, remove) | yes |
| Add slide | yes: upload an image or PDF from the phone or laptop (size cap) |
| Presenter: allow/decline knock, next/previous slide, stop, put slides in the recording | yes |
| Questions: show, hide, answered, remove, start fresh; join card on/off; clear | yes |
| Projector on/off | yes (it opens on the Mac's second screen) |
| Cameras on/off, microphone pick, Mac sound | yes |
| Notes: write a note, Mark this moment | yes (saved with the co-host's name) |
| Add camera (pair a phone) | no: it needs the Mac's screen; the page says so |
| Copy questions link | shown as text on the page instead |

## C5 Two layouts

- C5.1 Desktop: the console's own layout (sidebar, program preview, layouts row, questions, notes, the bottom
  bar), in the same look (DESIGN.md).
- C5.2 Phone: one column, thumb-sized controls, four tabs: Live (preview, Record bar, layouts and slides),
  Questions, Sources (presenter, cameras, sound, projector), Notes. The Record bar stays pinned at the bottom
  on every tab.

## C6 Later (not in the first build)

- C6.1 Smooth live preview video (direct link on the same Wi-Fi; a paid relay for elsewhere).
- C6.2 Co-host roles (e.g. questions-only helper).

## Build order

1. Server: co-host role, private invite token, knock/allow, state relay (SSE), action inbox, still upload.
2. Mac: one console state snapshot (Codable) used by both the console and co-hosts; co-host service; action
   inbox → `StageConsoleActions`; invite and co-host list in the console.
3. Desktop page. 4. Phone page. 5. Slide upload, notes, sound levels.
Each step checked with `scripts/check.sh` and the server's `npm test`; publishing the website asks first.
