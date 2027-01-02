# Greenroom Lab: labs, laptops, requests and the admin panel (step 2)

Screens approved by the owner 2026-12-31. Built. Rules: [lab-crew.md](lab-crew.md) (CR1 to CR9, CR21 to CR25, CR28, CR29). Server: `server/lab/` ([lab-web.md](lab-web.md)).
Sessions, chat, control and recording from the web are built too, and are specified in [lab-crew.md](lab-crew.md) and `server/lab/API-live.md`, not here. A booking decides who may start a session; what a Mac paired directly with a laptop may do is the agent's rule ([lab-merge.md](lab-merge.md), M5).

## LA1. Tables (made by hand in Catalyst, with the owner)
Every id below is our own random text, never a ROWID. Times are bigint milliseconds.
- `LabPlace`: `place`, `name`, `owner_id`, `owner_email`, `created`, `state` (`open`, `deleted`).
- `LabMember`: `place`, `email`, `user_id` (empty until they first sign in), `name`, `role` (`owner`, `admin`, `host`), `offered` (a role waiting for their yes: `admin` or `owner`),
  `laptops` (Long Text, JSON list; empty = all), `until_ms` (0 = no end date), `added_by`, `updated`. The owner has a row too.
- `LabLaptop`: `laptop`, `place`, `name`, `kind`, `os_name`, `version`, `fingerprint`, `public_key` (Long Text), `seen`, `state` (`linked`, `removed`), `created`, and for CR39 `tls_fp` and `bonjour_id` (the laptop's TLS certificate fingerprint and Bonjour id, from `here`).
- `LabBooking`: `booking`, `request_id` (shared by the laptops asked for together), `place`, `laptop`, `email`, `user_id`, `name`, `starts_ms`, `ends_ms`,
  `state` (`asked`, `held`, `declined`, `cancelled`, `ended`), `about`, `decided_by`, `updated`. "Mon to Fri, 10:00 to 13:00" is one row per day and laptop.
- `LabHistory`: `place`, `at_ms`, `who_email`, `action` (a fixed word), `about` (JSON: the names and ids the sentence needs, never what is being tested).
- `LabJoin`: `code_hash`, `fingerprint`, `public_key`, `name`, `kind`, `os_name`, `version`, `expires`, `place`, `state` (`waiting`, `claimed`, `joined`, `refused`), `tries`.

## LA2. Who may do what
Every page route: signed in (else 401), `mayUseLabs` with the email of the signed-in account (else 403, code `labs_domain`), then the role in that lab. The page never decides. Someone who is not an admin gets 404 on admin routes.
A member row counts only while `until_ms` is 0 or in the future. A person is matched by `user_id`, or by email while the row has none, and the id is filled in then.
May a person use a laptop now? A held booking of theirs running now is enough by itself; so is a member row that covers the laptop.

## LA3. Bookings cannot overlap
Only `held` rows hold time. To hold: under an in-process lock per laptop, write the row, read all `held` rows of that laptop that overlap, and keep it only when no other was there first
(lowest `updated`, then lowest `booking`); otherwise put it back to what it was and answer 409 with the times that are taken. This stays right when two servers run. Approving a request answers, per laptop,
which were held and which were not. An end equal to the next start is not an overlap.

## LA4. Routes under `/api/labs`
| Route | Who | What |
|---|---|---|
| `GET /` | anyone allowed | labs, my role in each, offers waiting for me; laptops with name, kind, `free` / `in_use` / `not_ready`, and when next free. Never names of people or what is tested |
| `POST /` | anyone allowed | create a lab (at most 3 open labs a person) |
| `PATCH`, `DELETE /:place` | owner | rename; delete (the name must be sent and match) |
| `POST /:place/requests`; `DELETE /:place/requests/:id` | anyone allowed; own, or an owner or admin for one approved booking that has not started | ask for laptops, days, hours, `about`; cancel (`{booking}` for one row; somebody else's needs it, goes in History and mails them; a running one is for Free up). A host with no end date holds free time at once (CR23), within their laptops |
| `GET /:place/mine` | anyone allowed | my requests and bookings |
| `GET /:place/requests`; `POST .../:id/approve`, `/decline` | admin | approve some or all laptops, optionally with other days or hours. Approving holds the bookings. It never widens or extends access somebody has: a live member row is left alone. Somebody with no live row becomes a host of exactly those laptops until the last booking ends |
| `GET /:place/calendar?from=` | admin | one week: held and asked bookings with names |
| `GET /:place/laptops`; `POST .../claim`; `PATCH`, `DELETE .../:laptop`; `POST .../:laptop/free` | admin | list, add by code, rename, remove, free up (ends the booking running now) |
| `GET`, `POST /:place/people`; `PATCH`, `DELETE .../:email` | admin (admin roles: owner) | add, change role, laptops or end date, remove. Nobody can change or remove the owner |
| `POST /:place/accept`, `/refuse`, `/leave` | the person | an offered role; leaving (not the owner) |
| `GET /:place/history` | admin | newest first, in pages |

Writes have the same-site checks and rate limits of the other Lab routes. Only emails in the allowed domain can be added. Mail (the existing invitation sender): to admins for a new request; to the person for
approved, declined, cancelled, added, offered a role, freed up. A mail that fails never fails the action; the answer says it was not sent.

Every cancellation is mailed to the person whose booking or request it was, with 12-hour times: their own, an admin’s, their removal from the
lab or their leaving it, the laptop being removed or leaving, and the lab being deleted. One mail each, naming the laptops and times.

## LA5. A laptop joins (CR8), and says it is there
The agent already has an ECDSA P-256 key and certificate; the server keeps its public key (SPKI DER, base64) and fingerprint (SHA-256 of that SPKI, lower-case hex). JSON over HTTPS, at most 8 KB, no redirects followed.
1. `sudo grlab join` (administrator only): `POST /api/labs/agent/join` `{key, fingerprint, name, kind, os, version}`, signed. Answer `{code, expires}`: six digits, once, 10 minutes. The laptop shows the code.
2. An admin types it: `POST /:place/laptops/claim {code}`. Wrong codes count against the person and the address (as Greenroom's code guard); the code is stored only as a keyed hash.
3. The agent asks `POST /api/labs/agent/joined` `{fingerprint}`, signed, every 3 seconds: `{state: "waiting"}`, `{state: "expired"}` or `{state: "claimed", lab}`. It shows "Join <lab>? (y/n)" and sends
   `POST /api/labs/agent/confirm` `{fingerprint, yes}`, signed. Only a yes makes the `LabLaptop` row, and answers `{laptop}`. The admin's page waits, and then shows "Laptop added".
4. The service sends `POST /api/labs/agent/here` `{laptop, version}`, signed, every 60 seconds with some jitter, slower after failures (to 10 minutes). Online = seen in the last 3 minutes.
   Answer `{state: "linked"}`, or `{state: "removed"}`: the agent forgets the lab. Any other answer or error changes nothing on the laptop.
   The set-up window does the same (PROTOCOL.md 14): a yes there, like leaving there, needs an administrator's password.
5. `sudo grlab leave`: `POST /api/labs/agent/leave` `{laptop}`, signed, and forgets it here even when the server cannot be reached. `grlab status` shows the lab.

**Signature.** Headers `x-lab-time` (ms), `x-lab-nonce` (16 random bytes, hex), `x-lab-signature` (base64; ECDSA P-256 with SHA-256, ASN.1 DER) over this UTF-8 text, joined with `\n` and no trailing newline:
`greenroom-lab-agent-v1`, the server's host name (lower case, no port when it is 443), method, path, time, nonce, lower-case hex SHA-256 of the body. The server refuses a time more than 5 minutes off (its own time is in the answer) and a nonce already seen in that window, and
checks with the stored key, except in step 1, where the key in the body must verify the signature and match the fingerprint.

On the laptop (PROTOCOL.md 14): `kind` is the model ("MacBook Air", `SystemFamily` on a PC; else `Mac` / `PC`) and `os` the readable version ("macOS 15.2", "Windows 11"). The service makes the requests, since only it can read the key on Windows; `grlab join` and `leave` ask it, so the agent must be running. `uninstall` asks the running service to send one leave first, waiting at most 5 seconds; if it cannot, it uninstalls all the same.

The server's address is a build constant (`lab::SERVER`), Lab's Development address since 0.1.13; going live needs a new release, and laptops join again. A hidden `--server` works in debug builds only.
Joining by itself lets nobody see or control a laptop: that needs a session's signed permission (CR20, `API-live.md`). What an admin may ask of one is the fixed list in LA7: it travels in the answer to `here`, and the agent answers with `did`. Direct pairing (CR10) is unchanged. No emails, window titles, Wi-Fi names or network addresses are sent.

## LA6. Pages
As drawn: the lab and its laptops, ask, waiting, other account; create a lab (small link) in three steps; Admin with Requests, Calendar, Laptops, People, History. Today shows my bookings and recordings. Lab's tokens and
shared components, the house menus and dialogs; works at phone width, by keyboard and with a screen reader. No dead controls: what somebody may not do, or a laptop cannot, is left out, not greyed. Start session and Record are on the live pages (`web/live/`).
"Add laptop" shows two commands: the install command, then `sudo grlab join` (Windows: `grlab join` as administrator).

## LA7. Looking after a laptop from the admin panel (asked for and screens approved 2026-12-31: `.context/lab-admin-look`, 6 to 6g)
Owner and admins of the lab only; never a host. This changes LA5: the agent does take requests from the server, from one fixed list and nothing else.

| Request | What the laptop does | If the laptop is off |
|---|---|---|
| `update` | installs the newest official release by its own rules (PROTOCOL.md 6.11: checksum, version check, rollback) | waits up to 7 days |
| `restart_agent` | restarts the service and the helper | given up after 10 minutes |
| `restart` | restarts the laptop | given up after 10 minutes |
| `lock`, `sleep` | as the power commands of 6.14 | given up after 10 minutes |
| `reset` | gets it ready for the next tester: quits open apps (one with unsaved work is left open and named) and empties the clipboard. Deletes no files | given up after 10 minutes |

- **How it travels.** The laptop asks, the server never calls it: the answer to `here` may carry `do: {id, name}`, one at a time. The laptop answers with a signed `POST /api/labs/agent/did` `{laptop, id, state, reason?}`
  (`started`, `done`, `failed`, `busy`). An `id` is carried out once, also after a restart. An unknown name is answered `failed` and does nothing.
- **The server sends a name, never an address, version, file, command line or text.** For `update` the agent finds the newest release itself, at the address built into it. So a stolen server or admin account can at worst restart, lock or
  reset a laptop, or bring it to an official release. This list is the one exception to CR20; seeing, controlling or recording still needs CR20's signed permission.
- **Never during a test.** The agent refuses everything while a session runs on it, whatever the server says. The server refuses all but `update` while somebody else's booking is running; `update` then waits until it ends. The page says which.
- **Consent.** `grlab join` says, before its "(y/n)", that the lab's admins can update, restart, lock and reset this laptop. A laptop that joined takes nothing after `leave` or removal.
- **Health.** `here` also sends the helper's five permissions, battery and charging, free disk space, whether a session is running, and the last update failure as a code. No app names, window titles, Wi-Fi names, addresses or error texts.
- **Health at a glance (owner, 2027-01-01).** The admin's laptop list shows each laptop's online or offline state, battery with charging, and when it was last seen, without opening it; an offline laptop's battery is said to be old or left out.
- **History** gets a row for each request and its result: who, which laptop, what. `restart`, `reset`, `restart_agent` and "Update all" ask first; `lock` and `sleep` do not.
- Update all: one request per laptop that is behind; each shows its own result.
- Not here, only in a session: seeing the screen, typing, opening apps or pages, network and permission switches.
- Ships before the next agent release, so a laptop needs the old way of updating once more only.

**LA7 in detail**
- **Table `LabCare`:** `care_id` Varchar 32, `place` Varchar 32, `laptop` Varchar 32, `verb` Varchar 16, `state` Varchar 12 (`waiting`, `started`, `done`, `failed`, `dropped`, `cancelled`), `by_email` Varchar 254, `asked_ms`, `expires_ms`,
  `started_ms`, `done_ms` bigint, `reason` Varchar 24. `LabLaptop` gains `health` Text (JSON) and `health_ms` bigint.
- **Routes** (owner, admin): `POST /:place/laptops/:laptop/care {verb}`; `DELETE /:place/laptops/:laptop/care/:id` (only while `waiting`); `POST /:place/care/update-all`; `GET /:place/laptops/:laptop` (the laptop's page: laptop, health, next booking,
  what is waiting or running, its last history rows). `GET /:place/laptops` also gives version, `behind`, and the first health problem.
- **`here`** sends `{laptop, version, care: 1, health: {permissions: {screen, camera, mic, accessibility, input}, battery?, charging?, disk_free?, session, update_failed?}}` and may get `do: {id, name}`. What a laptop does not report (a PC has other permissions) is left out and
  not shown. An agent without `care: 1` gets no `do`; its page gives the install command instead of Update.
- **`did`** `{laptop, id, state, reason?, left_open?}`. `busy` puts an `update` back to `waiting` and drops the others. `left_open`: at most 5 app names of 60 characters, only after `reset`, shown with that result for an hour, held in memory, never in History or a log.
- **Reasons:** `download`, `checksum`, `start` (did not start, went back), `newest` (nothing newer), `not_installed`, `no_helper`, `unknown`, `other`, and the server's `no_answer` (15 minutes after `started`).
- **Once only.** The agent writes the `id` to its state folder before it acts, and after a restart answers for the one it was carrying out: `restart` and `restart_agent` are `done`; `update` is `done` only when the running version is newer, else `failed` with `start`; `lock`, `sleep` and `reset` are `failed` with `other`, because it is not known that they finished.
- One request at a time for a laptop: while one is started, others are refused with 409 `care_running`. A waiting `update` does not block the rest.
- An admin's own booking does not stop their request; a session running on the laptop always does.
- **Newest version:** the server reads the public `docs/lab/latest` (at most every 10 minutes, 5 seconds at most). When it cannot, nothing is marked behind and Update is not offered. The agent never takes a version from the server.
- The hour limits and same-site checks of the other admin writes apply; at most 20 requests per laptop in an hour.

## Decided while building the server (`server/lab/API-labs.md` has the shapes)
- LA8: `LabBooking.scheduled_by` says who scheduled or gave a booking. Giving takes back only a host row still exactly as approving or
  scheduling that booking made it; somebody with other bookings keeps the access those give. Waiting rows of the same request stay with
  who asked, and the moved ones get a new request id. Scheduling for yourself mails nobody and says no "Scheduled by".
- LA8, changing a booking's time or laptops (`…/change`): the whole booking, the same person. The new rows are held beside the old ones,
  which are not in their way, and the old ones go only when all are held. The host row the booking made follows the new laptops and last end.
- LA3: "lowest `updated` wins" alone lets two servers both keep a time (the later write can carry the earlier stamp). So a row stays only when no other
  overlapping held row can be seen; when the only others are later ones, it waits 400 ms for them to step back.
- Booking at once is all or nothing. Approving is per laptop, all its days or none; what is not held, or not chosen, stays waiting.
- A person added as admin is a host at once, with the offer waiting. The lab's row says who the owner is, so handing over is one write.
- Removing a person cancels their bookings. Narrowing their laptops or end date cancels what the row gave and no longer does; a booking approved beyond the row stands.
- History also has `laptop_claimed` (the admin's part of a join).
- `GET .../laptops` also lists codes typed and not yet answered (`joining`), so the page can tell added, refused and ran out apart.
- A booking finished 14 days ago is marked `ended` and leaves the calendar.

## LA8. An admin schedules for somebody (owner, 2027-01-01; drawn first)
- **Schedule** on the admin's calendar: a person (an email of an allowed domain, in the lab or not), laptops, days and hours, and what it is for if they like. It is held at once under LA3's rules; nobody has to ask or approve. The person becomes a host of exactly those laptops until the last booking ends, as with an approved request (LA4); a live member row is left alone.
- They get a mail with the time and a link, and see it under their bookings like one they made. They can cancel it.
- **Give to somebody else**: an upcoming booking moves to another person at the same time and laptops. Both are mailed; the first loses only what that booking gave them. One that is running is not moved: hosting is handed over inside the session (lab-crew.md).
- Access without any booking stays as it is: People, add as host, with the laptops and an end date or none.
- All of it is in History: who, for whom, which laptops, when. Owner and admins only.
- **Approved (owner, 2027-01-01), built as drawn:** the person's booking says "Scheduled by" and who did it. Giving a booking moves all of it, every laptop and day.

## LA9. A host is somebody with a booking (owner, 2027-01-03)

Takes the place of what LA2, LA3 and LA8 say about host rows.

- Nobody is added as a host. A person is a host of a laptop through a booking they hold: they asked and an admin approved, or an admin scheduled or gave it. Nothing else makes one.
- A host may use exactly the booked laptops, in the booked hours only. Not before, not after, not between two days of one booking, also when the laptop is free. Running over during a recording stays as in CR14.
- So approving, scheduling, giving, changing, cancelling and freeing write bookings and no access of their own. `LabMember` holds the owner and the admins. Host rows left from before give nothing.
- The owner and admins use any laptop that nobody else has booked now, without a booking, and book at once. Everybody else asks.
- **Create a lab**, step 3: **Add admins**, which can be skipped. No choice of role.
- **Admin, People**: Add admin. Below the owner and the admins: the hosts, everybody with a booking that has not ended, each with their laptops and when their next or running booking is and ends. Their actions are those of the booking (change, give, cancel), not of a member.
- Removing a person from the lab cancels their bookings, as now.
- Web and Mac alike (CR41).

## LA10. Every permission is asked while the laptop is set up (owner, 2027-01-03)

- The set-up asks for all five, one after another, before it offers a lab: Camera, Microphone, Screen Recording, Accessibility, Input Monitoring. All are required: no Skip. The window stays, and comes back after a restart of any kind (ours, macOS's "Quit & Reopen", a log-in), at the first one missing.
- Whatever else macOS would ask for later because of something Lab does is asked there too, or Lab does not do it.
- A session never brings up a question or a card on the tester's screen by itself. What is missing is said to the crew in words, with an Ask button they press themselves.
- A laptop that misses one, also one set up before this or after macOS took one away, opens its set-up window again when no session is on. Admin and the start screen say which are missing, and that it is not ready.

## LA11. A lab is created from a link only (owner, 2027-01-02)

The owner: creating a lab "should be hard to find. i dont want too many people creating their own"; for the one person "we can send a link to create it". And "I don't want the optionally private lab. It should always be public". An earlier LA11, private labs, was dropped the same day before it was built.

- Every lab is seen by everyone in the company who signs in. There is no private lab.
- Nothing in the web app or the Mac app offers, links to or mentions creating a lab: no button, no small link, no empty state. Where there is no lab: "There is no lab yet."
- A lab is created only from a **create link**. It is made for one email address, works once, and ends after 7 days. Whoever runs the server makes it, with `server/lab/create-link.sh <email>`; there is no page for it.
- The link opens the three steps (name it, add a laptop, add admins), on the web only. The person signs in with that address. Any other address, a used, ended or changed link, and the page without a link all say the same: "This link does not work. Ask for a new one."
- The server holds to it: `POST /api/labs` without a good link is refused, whatever the page shows.
- Closed half-way, the lab exists from step 1. What is left is done in Admin.
- Labs made before this stay as they are. Takes the place of what LA1, LA9 and lab-web.md say about where a lab is created.

## LA12. A laptop in a session stays awake (owner, 2027-01-02)

"When the laptop is in a session, the tester device should not sleep."

- From the start of a session to its end, and while it records, neither the laptop nor its display sleeps by itself, and no screen saver or idle lock comes. A display that is asleep when the session starts is woken.
- It ends with the session, and also if the agent stops or crashes. Nothing in the laptop's own energy settings is changed.
- A closed lid, an empty battery or somebody choosing Sleep still put it to sleep. The agent says so to the server just before, and the crew reads "Lab-01 is asleep. Open its lid or press a key." (LA15's words). A laptop that only stopped answering "has not been heard".
- Mac and Windows alike.

## LA13. Hosts book, admins use directly (owner, 2027-01-02)

The owner: "Admins should not be able to book their own devices. They should just be able to use it directly. That would fix most of our confusions." Takes the place of an earlier LA13 of the same day ("No booking, no session", with an admin's Use now as a booking), and of what LA3 and LA9 say about admins booking for themselves. Drawings 2 and 3 in `.context/one-rule-look/` hold for hosts; 4 holds with Start session in the place of Use now; 5 is dropped.

- **The owner and admins have no bookings.** Nothing offers them one: no Book a laptop, no My bookings. The server refuses a booking for an owner or admin, asked for, scheduled or given: "Ada is an admin and can use any free laptop." One they still hold from before, or from before they became an admin, stays until it is over.
- **They start directly, in one place: Admin, Laptops, "Start session"** on a laptop that is free and ready. It opens the start step with that laptop chosen. No time to choose, and nothing that looks like a booking: while it runs the laptop is "In use by Ada", to others "In use", and it is free again when the session ends. A session left alone ends as it does now.
- If somebody has booked the laptop for later today, the admin reads so before starting ("Lin has it from 16:00"), and in the session before that time. Then CR14 holds.
- **Today, for an owner or admin**: sessions running now that are theirs (Open), then "Booked today" in the lab (who, which laptop, when; "Nobody has booked a laptop today."), then their recordings. No Start there and no laptop that looks as if it waits for them; one quiet button, "Open laptops", goes to Admin, Laptops.
- **Today, for everybody else**: their own bookings. None today: "Nothing booked today", "Ask for a laptop", and when the next one is. Later today: the laptop, the hours, "You can start at 15:00", Cancel booking, no Start. Running: "Yours until 16:00" and Start session. Not ready: what it needs in place of Ready.
- Admins still schedule for other people, and answer requests.
- Laptops paired with a Mac by code, and This Mac, are as before.
- Web and Mac alike (CR41, LA14).

## LA14. The Mac app and the website are the same pages (owner, 2027-01-02)

"What I see in the Mac app and what I see in the web app right now has too much of a difference. Make sure it's the same at least."

- The same three tabs, **Today, Recordings, Admin**, with the same content in the same order, the same words, states and buttons. What is on a page: the website is right. **How it looks: the Mac app is right** (owner, same day: "I like how the Mac app is visually"), and the website takes its look. The app's Laptops tab becomes Today.
- **Today** holds one's own bookings and recordings and nothing else: no list of the lab's laptops, no This Mac, no paired laptops, no network state of a laptop one has not booked. The laptops to choose from are in the booking dialog. One's bookings are listed on the page as on the web, not behind a link.
- A booking later the same day is "today": the card shows the laptop and its hours, never "Nothing booked today".
- **Admin** has the same five pages in both, in the Mac app's sidebar; the website gets that sidebar too on a wide window, and keeps tabs on a narrow one. Rename and Delete are in "Lab settings" at the sidebar's foot (narrow: after the tabs).
- What only the app can do is kept out of these pages: **This Mac** and laptops paired with this Mac by code are in the account menu, as "Test on this Mac" and, only if there are any, "Paired laptops".
- That a laptop is not on this Mac's network is said only on one's own running booking, in the place of Ready: "Not on this network", with "Join the same Wi-Fi as Lab-01 to start."
- A difference that has to stay is written here, with why: the app's window controls, the session's extra controls (CR44), and recordings kept on this Mac.

## LA15. A lab laptop stays reachable (owner, 2027-01-02: "That's what a true tester laptop should do. It should stay online. We should be able to wake it.")

- **Plugged in, a lab laptop does not go to sleep by itself,** also between sessions. Its screen still turns off and locks as its own settings say; only the computer stays on, online and ready. An admin can turn this off for a laptop (Admin, Laptops, its settings: "Stay online when plugged in"); it starts on.
- It is done by holding macOS awake (`caffeinate -s` or the same assertion), never by changing the laptop's energy settings, and stops with the agent or when the laptop leaves the lab. No `pmset disablesleep`. Windows: the same, by its own means.
- **On battery** it may sleep outside sessions, to save the battery. Uploads and sessions keep it awake as in LA12. Admin and the booking page say "On battery. Plug it in to keep it online."
- **Wake screen:** a laptop that is online with its screen off shows that, and the host (in their session) or an admin can turn the screen on. Starting a session does it by itself.
- **Before a booking** the laptop sets its own wake-up 10 minutes ahead (`pmset schedule wake`, only its own entries, removed when the booking is), for the case that it slept. It is a help, not a promise.
- **Really asleep** (closed lid, Sleep chosen, empty battery): the words say what to do: "Lab-01 is asleep. Open its lid or press a key." When somebody's Lab is on the same network, "Try to wake it" sends the wake signal (PROTOCOL.md 6.17) and says honestly when nothing happened after 30 seconds. On Wi-Fi it often does not work. The website cannot send it itself: another laptop of the same lab that is awake on that network does.
- **Passwords:** Lab never types, asks for, stores or gets around a laptop's password. A locked laptop says "Lab-01 is locked. Someone there has to unlock it." Set-up suggests a separate account for testing with nothing private on it, whose screen lock the admin may choose to turn off in the laptop's own settings.

## LA16. Signed agent releases (owner, 2027-01-02: "Yeah, do that"; before the wider rollout)

- Each release archive (Mac and Windows) has a signature file, Ed25519 over a short statement: product, platform, version and the archive's SHA-256. So a signed file cannot be passed off as another version or platform.
- The agent holds the public keys it accepts (two places: the one in use, and a spare for changing it) and installs nothing whose signature is missing or wrong, whoever asks: Admin, a paired Mac, or `grlab update`. It says "This update is not signed by Greenroom Lab, so it was not installed", Admin shows it as `signature`, and the agent in use goes on.
- Never an older version by an update asked for from Admin.
- The private key is never in the repo, on GitHub, in CI, on the server or in a log. It is in the release Mac's Keychain, with a copy the owner keeps offline. Windows archives are built by CI and signed on the release Mac after their checksum is checked. `Lab/scripts/release-agent.sh` signs, checks its own signature with the public key, and stops without the key.
- Order: the first release that checks signatures is installed by an agent that does not yet. From then on every release must be signed. Done in the next release, while there is one test laptop.
- The key is made with the owner present, at that release. Tests use a key of their own.
- What it does not cover: the first install by `curl | sh` (or `irm | iex`), which trusts the website and GitHub. Checking the signature there would add nothing, since whoever can change the archive can change the script. Apple's signing and notarising stay a separate question.
