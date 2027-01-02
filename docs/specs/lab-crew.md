# Greenroom Lab: labs, admins, hosts and crew

Agreed with the owner 2026-12-31 unless marked (proposed). Built on the branch and tested there; not yet tried on a real laptop, except what an entry marks as later. Follows [lab-web.md](lab-web.md) (its own web app, tables and address; account and WorkDrive shared with Greenroom).

## Words
- **Lab**: a named place with laptops and people. **Laptop**: a machine with the agent, belonging to one lab. **Session**: one host's round of testing on one or more laptops.
  **Tester**: the person at a laptop now. **Crew**: who the host invited to that session.

## People
| | Owner | Admin | Host | Operator | Moderator |
|---|---|---|---|---|---|
| Rename or delete the lab, choose admins, hand over ownership | yes | | | | |
| Laptops, requests, calendar, people, history | yes | yes | | | |
| Start a session on laptops they have access to | yes | yes | yes | | |
| Invite crew, end the session | | | own session | | |
| Control a laptop, draw, record, Next tester | | | own session | yes | |
| Watch, chat, write feedback, hold to talk | | | own session | yes | yes |

- **CR1.** Nothing is hard-coded. Any signed-in person can create a lab and becomes its owner; it is a row in Lab's tables. There is one lab for now, so
  "Create a lab" is only a small link under the laptop list, never a main button. If no lab exists yet, the page says so and offers it.
- **CR2.** A lab always has exactly one owner. Ownership is handed to an admin, who must accept. An owner cannot leave first.
- **CR3.** Owners and admins never see other people's recordings unless they are shared with them.
- **CR4.** Every admin action is in History: who, what, when.

## Access
- **CR5.** Signing in is enough to see the list of labs and their laptops; there is no lab link to paste or copy. Someone without access sees each laptop's name,
  kind and whether it is free, never who is using it or what is tested. They ask from that list: laptops, dates, what is being tested. Admins get an email and decide: approve, decline, change dates. Access ends by itself. Regular hosts can be
  approved with no end date.
- **CR29.** Labs are only for people whose email is in the company's domain: seeing the list, asking, hosting, operating, moderating, being an admin and creating a lab. Anyone else gets a page that says so.
  The domain is a server setting (`LAB_EMAIL_DOMAINS`), not in the code; the server checks the signed-in account's email on every call, exact match, and lets nobody in if the setting is missing.
  Testers need no account. Recordings are limited the same way: only people of the domain can upload, be shared with, or watch (owner, 2026-12-31).
- **CR6.** A booking holds a laptop for its time. Two bookings cannot overlap on one laptop. The server decides, never the page.
- **CR7.** Removing a person or ending access closes their live connection at once.

## Laptops
- **CR8.** A laptop joins with the agent installed by its administrator: the agent shows a code, an admin types it in the lab's Laptops page, both sides confirm the lab's name. The laptop keeps
  its own key; the code works once, for 10 minutes.
- **CR9.** A laptop belongs to one lab. Removing it on the web, or `grlab leave` on the laptop, ends it.
- **CR10 (changed by the owner, 2027-01-01).** Every laptop belongs to a lab and is added in Admin. Laptops paired directly with a Mac before keep working; no new ones are paired that way once the redrawn Mac app is built (lab-web.md LW10).

## Sessions
- **CR11.** The session lives on the server; the host is a person. If the host drops, it goes on and an operator may take over.
- **CR12.** One controller per laptop at a time, released after 2 minutes unused. One talker per laptop at a time: hold to talk, others see who is talking. Your voice goes only to the laptop you have
  open. Who spoke and when is saved.
- **CR13.** Next tester: closes the recording, clears Lab's test browser, new calibration, new tester label.
- **CR14.** Ends when the host ends it; after 30 minutes with nobody connected; or overnight. Never during a recording. When a booking runs out during a recording, it finishes first.
- **CR15.** Crew access ends with the session. Recordings go to the host's WorkDrive.
- **CR16.** Testers never see the chat, notes or names of the crew.
- **CR17.** Every chat message and note carries laptop, tester, recording and time.

## Settled after the first drawings (approved 2026-12-31)
- **CR21.** One request may name several laptops; an admin may approve some of them. One session may hold several laptops: crew, chat and website are shared; tester, recording, sections, control,
  talk and Next tester are per laptop. "Record both" starts them together. You hear only the laptop you have open; the others show when their tester talks.
- **CR22.** Adding someone by email gives access at once and emails them; they can leave. Becoming an admin, or the owner, must be accepted.
- **CR23.** A host with no end date books free time straight from the calendar, with no approval. Everyone else asks.
- **CR24.** A waiting request shows on the admins' calendar as an outline and holds nothing. The first approved gets the time.
- **CR25.** Free up (admins): ends that laptop's part of the session after any running recording is finished and saved. The host is told who did it.
- **CR26.** Taking control: ask, and the controller says yes or no; the host can always take it.
- **CR27.** Someone with the session link but no invitation asks to join; the host picks the role.
- **CR28.** Only the owner sees role changes for admins, Rename lab and Delete lab. Delete confirms by typing the lab's name; laptops become unlinked; recordings stay with their hosts.

## Live connection from the web
- **CR18.** WebRTC, straight to the laptop on the same network; the server only introduces the two. Other networks later, with a relay. A small measured trial comes first.
- **CR19.** On the web the agent records on the laptop and uploads after. The laptop never holds the host's WorkDrive token: it gets a short-lived permission for that one upload.
- **CR20.** Every command is checked by the agent too: a short-lived, signed permission naming the laptop, person, role and expiry. A stolen page address or the server's word alone is not enough
  to control a laptop.

## Building live sessions (decided 2026-12-31: laptop recording comes with them)
The screens 9 to 9k and 10 to 10d are approved. Sessions started from the web record on the laptop from their first version.
- **CR30.** A host who dropped out comes back as an Operator if someone took over, and may take hosting back with one press. If nobody took over they are still the host.
- **CR31. Live picture and sound.** The laptop's helper already makes H.264 and Opus. The agent passes those same frames into WebRTC; nothing is encoded twice. Connected straight on the same
  network; the server only carries the introductions. The trial (its own crate, not shipped) measures delay, loss and what Chrome and Safari ask of the person before anything is built on it.
  **Result (2026-12-31): yes, with conditions** (`Lab/Agent/trials/rtc/README.md`). Library: str0m, with the system's own crypto. Shown on one Mac in Chrome only. What is built on it must:
  - pace what it sends, follow the network's estimate, and let the helper lower its bitrate; let the page's buffer grow (0 to 200 ms) when frames are lost;
  - stamp control messages and drop late ones; release every held key and button when the control channel stalls, closes or changes hands;
  - sign its answer with the laptop's own key, so the page knows it is that laptop; renew the permission over the connection and close when it runs out;
  - keep the socket in the daemon (macOS asks nothing of it there), use one UDP port, and have `grlab install` open that port on Windows;
  - say plainly "This browser and the laptop can't reach each other on this network" when no direct way exists. A relay comes later.
  Still to try on two real machines before release: Safari, Wi-Fi, the firewall, Windows, an Intel Mac, a guest network, several viewers, more than ten minutes.
- **CR32. Recording.** The agent writes the same frames to the laptop's disk while they are made, whether or not anyone is watching. It survives a crash or a power cut up to the last second or so.
  A recording never depends on the network. The files become the same package as LW4 of lab-web.md, so the recording page plays both kinds.
- **CR36. Always on the laptop (owner, 2026-12-31).** Recording on the laptop is the default everywhere. From the Lab app on a Mac too (CR46); until that is built it records on the host's Mac. It uploads to the WorkDrive of whoever is
  the host when that recording starts; a later take-over does not move it (owner, 2026-12-31). A laptop that cannot record itself yet (an older agent, Windows until it is built) records on the host's Mac as today.
  WorkDrive must be connected before a session can record, and the start page says so. An upload carries on after a lost network, sleep or restart, and is checked against the laptop's file before that is deleted.
- **CR33. Disk.** A recording is refused with less than 5 GB free, warned about at 10 GB, and stopped and saved at 2 GB. A recording is deleted from the laptop only after the server has confirmed the upload, On the website, the owner can delete a recording that still waits on its laptop: it asks first, says it cannot be undone, and the laptop removes its copy when it next asks to upload it. The 10 GB warning is in the session and beside each laptop where a session is started.
  or when an admin or the host says so. "Reset for next tester" never deletes one.
- **CR34. Permissions.** The server signs each permission (laptop, session, person, role, expiry of at most 2 minutes, renewed while connected). The agent checks it itself, and checks the browser's
  connection fingerprint is the one named in it. Roles are enforced in the agent as well as on the server.
- **CR35.** The person at the laptop can always see that a session is on, and that it is being recorded, **without anything over what they test** (the owner, 2026-12-31: "non invasive"; it replaces the corner label and the red frame that were drawn).
  - One item in the Mac's menu bar, or by the clock on Windows: a red dot and "Recording" while a take is made, an eye and "Watched" while a web session is on and nothing is recorded. Windows shows the icon only, with the same words as its tooltip.
  - "Watched" stays for as long as the session is on, also when nobody has the page open.
  - Its menu is one line of what is captured now (screen, camera, microphone, computer sound). No button in it, and never a name, a task or the tester's label.
  - No card, message, sound or notification at the start or end of a session or a take: the cards "Session on", "Session ended" and those of a take started by a web session go. Hosts tell testers in person.
  - It may be seen in the recording, as the rest of the menu bar is. A click on it is not written in the activity log.

- **CR37. Gaps found while building the pages (2026-12-31).** Server and page, contract in `server/lab/API-live.md`: the snapshot's `laptops[]` gets `key` (the laptop's public key, SPKI DER base64) so the
  page checks the laptop's signed answer; crew entries get `starter: true`, who cannot be changed or removed; `/record` takes `camera: false`, and the signed order then carries `"camera": false`; changing
  or removing a crew member moves the email from the address to the body. The laptop's half of the connection is `Lab/Agent/PROTOCOL-live.md`.
- **CR38.** Sections in a web session: LW9 in `lab-web.md`. The server's log keeps them (who, which laptop and take, the server's time, the name), and they go into the recording's package when it is finished. The start page asks for no tasks.
- **CR40. Straight from the laptop to WorkDrive (owner, 2026-12-31).** The laptop uploads its recordings to the host's WorkDrive itself; nothing of them is stored in Catalyst.
  - The host approves one more permission, once: create files (`WorkDrive.files.CREATE`, `ZohoFiles.files.CREATE`), kept apart from the full WorkDrive connection, which never leaves the server. Zoho cannot narrow it to a folder or a file.
  - For one finished recording the server makes the folder and the upload, and gives that laptop a pass from this permission alone (Zoho's passes last an hour). A new one only while that upload still runs. The laptop keeps it in memory: never on disk, in a log, on a command line or with the helper.
  - The server, with its own connection, checks name and size of every file (and content as far as WorkDrive lets it) before it says done; only then does the laptop delete its copy.
  - First trial (2027-01-01): the create permission cannot list, read, download, rename, move or trash. Given an id it can replace a file, copy it, make folders and make a share link. So: try `ZohoFiles.files.CREATE` alone (only sending bytes) first; a laptop is only ever given the id of that one recording's own folder. Small files (33 MiB refused, 200 MiB taken) go in one request instead of chunks.
  - Trials with junk files on Development first: what the permission can and cannot do, chunks, resuming with a new pass, repeats. If it fails, the way through Catalyst storage needs the owner's yes.
  - Second trial (2027-01-01, 65 MiB files): works. The server creates and commits, the laptop sends the chunks; the file came back with the same SHA-256. Chunks are exactly the session's `chunk_size` (16 MiB at 64 to 200 MiB, 64 MiB at 3 GiB), in order; anything else is 412 and the answer's `next_chunk` says where to go on. A chunk sent twice and an early or second commit are 412 and do no harm. A new pass mid-upload works. Only the server can read the progress. Sessions last 7 days. Sessions are refused under a size between 40 and 64 MiB. WorkDrive gives no checksum: sizes are checked.
  - Third trial (2027-01-01): `ZohoFiles.files.CREATE` alone is refused everything, chunks too (403). So the pass needs both scopes, and what limits it is that it lasts an hour, stays in memory, and the laptop is told no id but that recording's own folder.
  - The owner knows what the pass can do (replace, copy or share a file whose id is known) and chose this way over Catalyst storage (2027-01-01).
- **CR42. What is kept where (owner, 2027-01-01).** Catalyst runs the lab; WorkDrive keeps everything of a recording.
  - **A laptop's status** (seen, battery, charging, disk, permissions, session) lives in the Catalyst Cache, one key per laptop, the newest replacing the last. Online is still "seen in the last 3 minutes", by the time inside the value, never by the key being there.
    The Data Store row is written only when the laptop comes back online, when something other than battery, charging or free disk changes, and otherwise at most every 6 hours, so "last seen" survives. If the cache is out or has no segment, every check-in is written to the row, as before.
  - **Chat and notes** are in the session's log while it runs. At upload the chat of that recording is written to the host's WorkDrive as `chat.jsonl`, in a folder of its own (CR52). `lab-web.json` never names it and no route serves it: people a recording is shared with in Lab see the notes, never the chat.
  - Their words are removed from Catalyst once the session has ended and the server has checked that recording in WorkDrive with the file in it. Chat outside every recording: 24 hours after the session ended. While an upload waits, they stay. The log's rows, numbers and everything else in it stay.
  - Never removed unless its file was written and checked: a recording uploaded before this keeps its chat in Catalyst. Notes outside every recording are kept until the owner says otherwise.
  - Data Streams (chat and changes pushed instead of asked for) is tried after the real try: it keeps messages for 48 hours, channels are made by hand in the console, so sessions share one and only "something changed" may go through it. Asking the server stays as the way back.
- **CR41. Web and Mac go hand in hand (owner, 2027-01-01).** Whatever one can do the other can: labs, booking, scheduling, laptops, people, crew, chat, control, drawing, recording, sections, recordings. Both use the same routes, and a new feature is planned for both.
  - Built in the Mac app, 2027-01-01: everything of a lab (create, book, ask, schedule, Admin). Missing: crew, chat, roles and next tester in a session; they come with CR39, step 2 (Mac and web people in one session).
  - Missing on the web: the other laptop switches, live eye tracking.
  - Built on the web, 2027-01-01 (host and operator; the laptop refuses a moderator): the Mac's draw bar under the picture (pen, highlighter, arrow, eraser, six inks, Undo, Clear, Done; not at phone width, like control), and volume, mute and brightness. Undo and the levels need the newer agent; an older one shows neither.
  - Only on the Mac: Newbie (its AI runs from there) and This Mac.
- **CR46. From the Mac app too (owner, 2027-01-02: "It should always record on the tester's laptop").** This ends the delay agreed earlier the same day. It is built next, together with CR39 step 2, because both need the Mac's session to be a session on the server.
  - A lab laptop's session started in the Mac app records on the tester's laptop exactly as one started on the website: same files, same limits (CR33), same upload by itself to the WorkDrive of the host at the start, same deletion on the laptop once the server confirms it. Nothing of it is written to the host's Mac, and the Mac's free space plays no part.
  - The Mac app shows the laptop's recording state, its free space by name ("Lab-01 has 8 GB left") and the upload's progress, and plays the recording from Recordings like the website.
  - If the laptop cannot record, Record says why. It never quietly records on the Mac instead.
  - Exceptions, said before Record is pressed ("This one is saved on your Mac"): a laptop paired by code that is in no lab, This Mac, an agent too old for it, and Windows until it can record itself.
  - Recordings already on the host's Mac stay there and keep working.
  - The website shows the laptop's low disk warning at 10 GB, by name.
  - Built in the Mac app, 2027-01-02.
- **CR43. Slowing the tester's internet (planned, not started; owner, 2027-01-02: "leave it in the plan for now").** Draw it for web and Mac and show it before building; after the real try on a laptop.
  - A Network control beside volume and brightness, for the host and operators: Normal, Slow 3G, Patchy Wi-Fi, Offline, Custom (speed, delay, loss). The crew always sees when it is on; the tester is not told. It is an event on the recording's timeline.
  - It covers every app on the laptop. Traffic to the crew's computers and to Lab's server is never slowed, so video, control and recording go on in Offline too, with no second wired link (the first version slowed the whole Wi-Fi and needed one).
  - Back to Normal by itself: next tester, end of the session, restart or stop of the agent, and 10 seconds without contact with Lab.
  - Mac first (`pf` and `dnctl`); Windows needs another way. The rules, presets and safety code of the first version are in commit 788c6188 (agent) and 4f10a3b7 (host), never tried on a real laptop. Leaving out Lab's own traffic is new: try that first, on a test laptop, never on the owner's Mac.
- **Out of scope (owner, 2027-01-01):** connecting from outside the laptop's network; Windows recording to its own disk, for now.
- **CR39.** The Lab app on a Mac without pairing codes (owner, 2026-12-31; built after web sessions work on real laptops, its laptop list and start screen drawn and shown first).
  - The host signs in, sees the laptops they may use now beside those they paired themselves, and presses Start session. No code. Laptops already paired by code keep working; no new ones are paired that way.
  - The server checks the booking and signs a short-lived permit for that Mac's certificate, that laptop, session and role, and gives the Mac the laptop's public key. Each side checks the other; the connection is today's direct one, on the same network.
  - The permit is renewed while the booking or role allows it; when it ends or is taken away the laptop closes the connection.
  - Build it now (owner, 2027-01-01), step 1 only. In detail:
    - The server signs a `mac` permit (CR34's key, same 2 minutes): laptop, session, person, role, and `fp`, the SHA-256 of the Mac's TLS certificate. With it the Mac gets the laptop's TLS certificate fingerprint and Bonjour id, both reported by the laptop over its signed channel.
    - The laptop lets a certificate it never paired with through the TLS handshake only while the server's signed order says that a Mac session is on, and then serves nothing until `open` carries a valid permit for the certificate actually used. Such a Mac is never put in the trust store.
    - The Mac finds the laptop by its Bonjour id and pins the fingerprint. Not found: "not on this network", never another laptop.
    - The Mac renews the permit on the control connection; 30 seconds after the last one ends the laptop closes every connection of that session. End, take-away and removal work as in a web session.
    - Everything of CR20 stays: the server cannot itself see or control a laptop. One use at a time: a web session, a permitted Mac or a paired Mac; the others hear busy.
  - Step 1: the Mac connects this way. Step 2: a Mac host and web crew in one session at once (today the laptop is held by one or the other).
  - **Step 2, the design (2027-01-02).** There is one kind of session. The Mac app is one more page of it that happens to get its pictures another way.
    - A linked Mac (device token) uses the same live API as the website for everything a session is: start with several laptops, state, crew, invites, knocks, roles, take-over, next tester, sections, notes, chat, record, stop, control, talk, end. The separate `mac` sessions of step 1 go away.
    - Only pictures, sound, input, drawing and laptop controls go straight to each laptop, over the Mac's own connection. For it the Mac asks the session for a `mac` permit per laptop, with its certificate; the permit carries the person's role, and is renewed and taken back like a browser's.
    - The laptop lets such a certificate in while its signed order says that session is on, whoever started it and from where. Browsers and Macs are equal members of it at the same time, in any mix: a Mac moderator in a web host's session, two Macs, or none.
    - Who controls, talks, points or records is decided by the server's signed order for all of them alike. In a lab's session the laptop refuses a Mac's own recording and own control requests outside it.
    - The laptop captures and encodes each picture once for all who can share it.
    - Laptops paired by code outside a lab keep the old connection, unchanged. An older agent says it needs an update.

## Order
1. Lab's web app, sign-in, upload and recordings (built, on Development).
2. Labs, people, laptops joining, requests, calendar, admin panel, looking after laptops: [lab-admin.md](lab-admin.md) (built, on Development).
3. At the same time, apart from each other: (a) the WebRTC trial; (b) recording to the laptop's disk; (c) sessions, crew, chat and notes on the server.
4. The laptop's upload, the live pages, watching, talking and control from the web, on top of 3.
5. A new agent release and Production, each with the owner's own yes.

## CR44. One layout for a session (owner, 2027-01-02; drawn and approved)

The owner did not like having to press a card to get to the big picture. Drawings: `.context/one-rule-look/6` to `8`.

- A session opens in the big picture of its first laptop. There is no page of checks before it and no way back to one.
- Checks are not listed. Only what is wrong is said, beside the laptop's name on the picture ("Camera is not ready"), with Ask where there is one. "Test website is not open" is said only when the session has a website.
- One laptop: no column on the left. Several: a narrow one (132 px on the web; the same feel in the Mac app), each with a small picture, its name, a dot (lime ready, red recording, grey lost) and the recording's time or "Lost". The whole name on hover and to a screen reader.
- The controls are one row: Take control, draw, volume and brightness; Hold to talk in the middle; the tester's name, Record and "…" at the right. While recording: Add section and Stop. Next tester and Calibrate eyes (Experimental) are in "…". Buttons with only a picture have a name on hover and for a screen reader.
- A phone keeps every control; the row may become two there, and the laptops a strip above the picture.
- Nothing that could be done before is lost.

## CR45. The same controls on the website and in the Mac app (owner, 2027-01-02)
The owner: the controls under the picture "should be the same in both the web and the Mac". This replaces the row of controls in CR44; the rest of CR44 stands. The Mac app's row is the model.

- **One row, same order, words, pictures and states:** Hold to talk, Listen, Draw, Point, "…"; at the right the tester's name and Record (while recording: Add section and Stop recording). Volume, brightness, Next tester, Calibrate eyes (Experimental) and the rest are in "…", in the same order in both.
- **View | Control** is a switch at the top right in both. There is no Take control button in the row. Who has control is said on the picture.
- **Listen** is a real button and starts off. Pressed: "Listening". Off means no sound from the laptop is played; the recording has it all the same. It is off again for the next session, and stays as it was when another laptop is opened.
- **Point** shows the laptop's person where you point, as the Mac app does, while viewing. For host and operator. It is not recorded as the tester's pointer and not in a heatmap.
- **Control opens full screen**, in both, at the press itself. In full screen: the picture alone on black, a small bar at the top with Point, Draw, Listen, Exit full screen and End control. Ending control goes back to View and leaves full screen. Leaving full screen by hand keeps control, in the window.
  Ways out are the Mac's: holding Esc (1.5 s), Ctrl+Option, or the bar. In browsers that let a page hold the keys (Chrome, Edge) Esc and the system shortcuts go to the laptop; in Safari and Firefox a short Esc leaves full screen, and the bar says so. If control is refused, full screen closes again with the reason. A phone has no Control.
- **The same keys:** M Listen, L Point, Space held to talk while viewing, the Draw keys, Ctrl+Cmd+F or F for full screen.
- **Dragging works:** press, move and let go on the laptop does what it does by hand: move a window, select text, drag a file, move a slider. So do double click and triple click, and a drag that leaves the picture's edge ends where it was let go.
- Roles are as before: a moderator has Hold to talk, Listen and the picture.


## CR47. The session's side panel: Crew, Test, Heatmap, Laptop (owner, 2027-01-02; drawn and shown)

Drawings: `.context/controls-look/1` to `6`. For the website and the Mac app at once (lab-same.md). It replaces the "…" menu and the tester's name in the row of CR45; the rest of CR45 stands.

- **Under the picture:** Hold to talk, Listen, Draw, Point; at the right Record, with an arrow for camera and microphone in the recording (while recording: Add section and Stop recording). **On the picture:** the laptop's name and Full screen. **At the top:** View | Control, End session.
- **The side panel has four segments**, always in this order, one open at a time; Crew is open at the start, and the choice stays while the session lasts.
  - **Crew:** people and roles, Invite, Notes | Chat. Unread chat is counted on the segment.
  - **Test:** the tester's name, Rename, Next tester; before: Prepare the laptop, Calibrate gaze (Experimental); after: Put the laptop back.
  - **Heatmap:** switches for Clicks, Pointer and Gaze (Experimental), in any mix, each with its own colour and a key on the picture; Last 30 seconds | Since the start. Only the crew sees it. What the crew does while controlling is left out. Gaze says why it cannot be turned on: not calibrated, or, on a lab’s laptop in both apps, "Live gaze does not work on a lab’s laptop yet.", with the switch greyed.
  - **Laptop:** Sound (volume, microphone, play through), Screen (brightness, dark mode, Night Shift), Connections (Bluetooth, which asks before off; Do Not Disturb; Wi-Fi name), Battery with power mode, Open a website or app, Details and permissions (also: show which laptop this is, picture quality), Lock, Sleep, Restart (Sleep and Restart ask first).
- Only what that laptop can do is shown. Power mode is Low, Automatic, High; High only on Macs that have it. The laptop's own setting comes back after the session.
- Roles: a moderator has Crew and Heatmap; Test and Laptop are for the host and operators.
- With several laptops the panel is about the one in the big picture, and says its name.
- In full screen control, Laptop in the bar opens the same segment over the picture.
- Shortcuts are listed in the Help menu (Mac) and under "?" (website).
- **Newbie** (owner, 2027-01-02: "Don't do any major changes because of Newbie. We can build Newbie later"): Beta, Mac only. It keeps working as it is and is one row at the end of Test in the Mac app. Nothing else is designed, changed or held up for it.

## CR48. The crew's voices are in the recording (owner, 2027-01-02: "on the website it won't record our voice. That is a problem")

- While a laptop records, what a crew member says to the tester is saved too, from the website and the Mac app alike. Only while they hold to talk; never otherwise.
- It is saved **on the tester's laptop**, from the voice that arrives there to be played: one clock, one set of files, one upload. Nothing on the speaker's own computer, nothing to line up or mix by hand.
- One track per person, beside the tester's microphone and the laptop's sound, silent where they did not talk. The player plays all together and can turn each on or off. The laptop's own sound track does not hold them.
- The laptop is never told a name (CR16): it files a track under the person's id, and the server puts the name in when the upload finishes.
- Everybody in the crew is told once, by the Talk button: "Recorded while recording".
- People the recording is shared with hear them. Recordings made on the host's Mac before keep their "Control room" track.

## CR49. Private messages (owner, 2027-01-02; drawn and approved)

- In Chat, "To" is Everyone at first, or one person of the crew. Any crew member can write to any other. Only those two see it; the host does not see others' private messages.
- **Private messages are never saved:** not in the recording, in `chat.jsonl`, in WorkDrive, an export or a log. They are on the server only so they can be delivered, and their words are deleted when the session ends, for both.
- The field says so while one is being written: "Private. Not saved, gone when the session ends." For Everyone: "The crew sees this. Saved with the recording. The tester never sees it."
  While nothing records, the line for Everyone is "The crew sees this. Not recording, so it is not saved. The tester never sees it."
  Drawings: `.context/controls-look/7` and `8`.
- A private message looks different from the others and says to whom; a reply goes back to the same person. Changing session or closing Chat puts "To" back to Everyone.
- The tester never sees any chat, and the laptop is never sent any (CR16).

## CR50. Sound without a noticeable delay (owner, 2027-01-02: "the audio going back and forth seems delayed")

Goal on one network, both ways, website and Mac app: under about 150 ms from mouth to ear in the middle of talking, never growing during a session, and the first word after pressing Talk is heard. Read in the code, not yet measured:
- **Crew to tester:** the laptop holds up to 3 seconds of voice (`TalkRules.maxQueuedSeconds`), meant for while its speaker opens. What queued up then is played in full, so the rest of that talk stays that far behind. Nothing ever catches up.
- **Tester to crew, Mac app:** up to 12 blocks may wait (`LabMonitorMix.maxPending`); after a hiccup it stays behind, because a microphone has no gaps.
- **Website:** Talk waits for the microphone, then the server, then the laptop's next poll, one after the other, so the start is late or cut.

To do:
- Every player of live sound keeps a small target (about 60 ms, up to about 120 on a bad network) and catches up by leaving out silence first, then by playing slightly faster or dropping a little with a short fade. Never a backlog of seconds.
- The speaker, the microphone and permission to talk are made ready at the same time, and ready before the press where that is possible without the microphone light being on all session.
- Recordings keep every sample: catching up is only for live playing. CR48's tracks are saved from what arrives.
- Measured, not guessed: the delay of each part is written to the log as numbers, and shown in the laptop's details. Bluetooth headphones add their own delay of 0.1 to 0.3 seconds, which Lab cannot remove; the crew is told when theirs are Bluetooth.

## CR51. The laptop goes back by itself after a session (owner, 2027-01-02: "after a session go back")

- When a session ends, whoever ends it and however (End session, the booking's end, the host gone for good), the laptop's volume, mute, sound output, microphone level, dark mode and Night Shift are as they were when the session began. The power mode already was. Not asked, not announced.
- Only what Lab changed during that session is put back. A setting the tester changed by hand afterwards stays as the tester left it.
- Do Not Disturb cannot be read, so it is switched off if Lab switched it on, and left alone otherwise.
- What it was is written down before the first change, so an agent or laptop that restarts still puts it back. Between two testers of one session nothing goes back by itself; "Put the laptop back" stays for that.
- Same for the website and the Mac app, because the laptop does it. Windows: the same for what it can read.

## CR52. The crew's chat has its own folder (owner, 2027-01-02: "go as you suggest")

- The public chat of a recording is saved in the host's WorkDrive, not in the recording's folder but in "Crew chats" beside the recordings, one file per recording, named so that a person can tell which recording it belongs to. Sharing a recording's folder in WorkDrive then never shares the chat.
- Nothing in the recording's folder names it or says where it is. The server knows, for the host's own player. Deleting the recording deletes its chat too.
- Chats already saved in a recording's folder stay where they are. Private messages are never saved (CR49).

## CR53. A laptop in a lab is the lab's (2027-01-02)

- A laptop that is in a lab is used through the lab only: its bookings count and it records on itself (CR46), also for a Mac that was paired with it by code before. That Mac's pairing is not deleted; it counts again if the laptop leaves the lab.
- It follows from the owner's rules "hosts only through bookings" and "it should always record on the tester's laptop"; the owner was told.
- How the Mac app knows: the id the laptop advertises on the network is the one a pairing is kept under, and the server says that id (`GET /api/labs` for every laptop of the person's labs; `mac-permit` for a session joined). The app saves the answer with the pairing, so it holds offline and signed out. It goes only when that lab is listed without the laptop; somebody who has left the lab, or been removed, cannot learn that, and pairs again.
- Not covered: a Mac that has never been told (paired by code, and not signed in to that lab since), and a Mac of somebody outside the lab, connect by their pairing, because the laptop still accepts it. Refusing it needs the agent: while it is in a lab, answer a paired host's `open` with an error of its own (say `lab_only`) and keep the pairing.
