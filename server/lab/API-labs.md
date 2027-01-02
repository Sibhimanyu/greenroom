# `/api/labs`: the requests and answers

Spec: `docs/specs/lab-admin.md` (LA4, LA5). All sample data is made up. Times are milliseconds since 1970. Ids (`place`, `laptop`, `booking`,
`request`, `join`) are 32 hex characters. A key marked `?` may be absent.

## Mail for a cancelled booking (LA4)

Every cancellation is mailed to the person whose booking or request it was: `DELETE …/requests/:id` (their own or an admin's),
removing a person, leaving, removing a laptop, the laptop leaving by itself, deleting the lab. One mail each. Those answers carry
`"mail": "sent" | "not_sent"` when there was somebody to tell. Times are written in `tz` from the body (the pages add it to every
`DELETE`), else UTC, and always name the zone. A laptop that leaves by itself is mailed from `MAIL_FROM` only.

## Every page route

- Signed in by the web cookie (or a linked Mac's token). A write (`POST`, `PATCH`, `DELETE`) from a page needs the header `x-greenroom: 1`.
- Bodies are JSON, at most 20 000 characters. Unknown keys are ignored.
- An error is `{"error": "Words to show.", "code": "..."}`.

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | something in the body or address is not right (`error` says what) |
| 401 | `signed_out` | not signed in |
| 403 | `labs_domain` | the account's email is not of the company's domain. Also `domains: ["example.com"]`, the allowed ones (`[]` when none is set). `/api/lab/` answers the same |
| 403 | `forbidden` | a write without `x-greenroom: 1` |
| 403 | `link` | creating a lab without a good create link (LA11) |
| 403 | `owner_only` | an admin trying something only the owner may |
| 404 | `not_found` | no such lab, request, laptop or person; or not yours to see (every admin route for a non-admin) |
| 405 | `method` | wrong method |
| 409 | `is_admin`, `taken`, `name_mismatch`, `owner`, `already`, `not_admin`, `not_in_use`, `not_waiting`, `running`, `old_agent`, `no_version`, `newest`, `care_running`, `care_waiting`, `in_use`, `session`, `started` | see the route |
| 429 | `slow_down`, `too_many` | rate limit (60 writes a minute a person; wrong laptop codes), or too many of something |
| 503 | `not_ready`, `unavailable` | the server's tables are not there, or it could not check the sign-in |

`mail` in an answer is `"sent"` or `"not_sent"`. It is absent when there was nobody to mail. The action is done either way.
Roles are `"owner"`, `"admin"`, `"host"`, or `""` for none. `offered` is `"admin"`, `"owner"` or `""`.

## Who is a host (LA9): what changed

A host is somebody with a booking, and may use exactly the booked laptops in the booked hours. Not before, not after, not between two days,
also when the laptop is free. The owner and admins use any laptop nobody else has booked now, and are the only ones who book at once.
Nothing makes a member row but being an admin; host rows written before give nothing and are not listed.

| Route | What changed |
|---|---|
| `GET /api/labs` | `role` is `host` while you hold a booking that has not ended. `until`: for a host the end of your last such booking, else 0. `allowed`: your booking runs now, or you are owner or admin and nobody else's does |
| `POST …/requests` | only the owner and admins get `state: "held"`; everybody else is answered `asked` |
| `POST …/approve`, `schedule`, `give`, `change`; cancel; `free`; removing a laptop | same requests and answers. They write bookings only: access follows the booking |
| `GET …/people` | hosts are listed from bookings, with a new `next`. Member entries have `laptops: []`, `until: 0` |
| `POST …/people` | admins only (owner). `role: "host"` is 400. `laptops` and `until` are not read. No "added" mail |
| `PATCH …/people/:email` | owner only. `laptops` and `until` are not read (alone: 400). `role: "host"` takes admin, or the offer, away |
| `DELETE …/people/:email`, `leave` | also for somebody who only has bookings |
| history | `person_added` is no longer written |
| `GET /api/labs/live/laptops` | only laptops of a booking running now, or (owner, admin) free of others. `until` is the booking's end, else 0 |

## Hosts book, admins use directly (LA13)

The owner and admins have **no bookings**. They start directly on a laptop that is free and ready (`POST /api/labs/live`,
the LA9 rule unchanged: a laptop nobody else has booked now). Everybody else starts only on a laptop they booked, in its hours.

### 409 `is_admin`

`{"error": "Ada is an admin and can use any free laptop.", "code": "is_admin"}` (the name, else the address). Nothing is written.

| Route | When |
|---|---|
| `POST …/requests` | I am the owner or an admin |
| `POST …/schedule` | `email` is the owner's or an admin's (mine too) |
| `POST …/requests/:request/give` | the same, for who gets it |
| `POST …/requests/:request/change` | the booking is an owner's or admin's (from before): it can only be cancelled |
| `POST …/requests/:request/approve` | whoever asked is an admin by now (decline it instead) |

Somebody asked to be an admin who has not accepted is not one yet. A booking an admin still holds from before, or from before they became
one, stays until it is over: it is listed, used and cancelled as any other.

### Who is using a laptop, and who has it next

Laptop objects, for the **owner and admins**: in `GET /api/labs` (`labs[].laptops[]`), `GET …/laptops` (`laptops[]`) and
`GET …/laptops/:laptop` (`laptop`).

- `state` is `in_use` while a booking runs **or a session holds the laptop** (for everybody, as `GET /api/labs` already did).
- `using`?: `{"name": "Ada", "email": "ada@example.com", "since": 1798718400000, "mine": true}`: a session holds it and no booking runs
  now. Say "In use by Ada". Absent otherwise. Others never get it: to them it is "In use".
- `next`?: `{"starts", "ends", "name", "email"}`: the next booking that has not started. "Lin has it from 16:00" when it starts today.
  Others never get it. (`GET …/laptops/:laptop` has had `next` beside `laptop`; that stays.)

### In a session

A laptop of a snapshot (`GET /api/labs/live/:id`, `…/changes`) has `next`?: `{"starts", "name"?}` when the session's starter is on it with
no booking and somebody's booking begins within 24 hours. `name` only for the starter. At `starts` CR14 holds as before.

### Today

- **Owner or admin**: the sessions of `GET /api/labs/live` that are mine; "Booked today" from `GET …/calendar?from=<ms of local midnight>`,
  the `held` rows with `starts` before the next local midnight and `ends` after now (`name`, else `email`; laptop names from `GET /api/labs`).
- **Everybody else**: `GET …/mine` as before. A booking that starts later today is today's.

## Bookings an admin made (LA8): `scheduledBy`

Every booking object in an answer may carry `"scheduledBy": "ada@example.com"` and `"scheduledByName": "Ada"`: an owner or admin
scheduled it for the person, or gave it to them. Both keys are **absent** on a booking the person made or asked for, and on every row
made before this. `scheduledByName` is `""` when the lab knows no name for that address: show the address.

| Answer | Where the two keys are |
|---|---|
| `GET …/mine` | each of `requests[].rows[]` |
| `GET …/calendar` | each of `bookings[]` |
| `GET …/laptops` | `laptops[].now` |
| `GET …/laptops/:laptop` | `laptop.now` and `next` |
| `POST …/schedule`, `POST …/requests/:request/give` and `…/change` | at the top of the answer and in each of `rows[]` |

Waiting requests (`GET …/requests`) and the answers to asking and approving never carry them: a scheduled booking is held at once.
`GET /api/labs` carries no bookings.

## `GET /api/labs` (anyone allowed)

```json
{"me": {"email": "ada@example.com", "name": "Ada Lovelace"},
 "labs": [{"place": "0f…", "name": "Design lab", "role": "host", "offered": "", "until": 1798800000000,
           "laptops": [{"laptop": "1a…", "name": "Window desk", "kind": "MacBook Pro", "state": "free", "freeAt": 0, "allowed": true},
                       {"laptop": "2b…", "name": "Corner", "kind": "ThinkPad", "state": "in_use", "freeAt": 1798725600000, "allowed": false}]}],
 "offers": [{"place": "0f…", "name": "Design lab", "role": "admin", "by": "grace@example.com"}]}
```
- To the Mac app only, each laptop also has `"bonjour"` (the id in its TXT record, `""` until it has said one), whether or not I may use it: a laptop of a lab is the lab's also to a Mac paired with it (CR53).
- Every open lab is listed, whatever my role. `role` is `host` while I hold a booking that has not ended (LA9). `until`: then the end of the
  last one, else 0.
- `state`: `free`, `in_use` (booked now) or `not_ready` (not seen for 3 minutes, or, since LA10, a permission is not allowed). `freeAt`: when the bookings running now end, else 0.
- `allowed`: I may use this laptop now: a booking of mine on it is running, or I am owner or admin and nobody else's is. No names of people and
  nothing about what is tested.

### `missing`: a laptop without a permission (LA10)

Every laptop object (here, `GET .../laptops`, one laptop's, `GET /api/labs/live/laptops`, a session snapshot) has
`"missing": ["accessibility", "input"]` while the laptop is online and says a permission is not allowed; otherwise no such field. Keys, in
this order: `screen`, `camera`, `mic`, `accessibility`, `input`. Words: "Needs Accessibility and Input Monitoring on that laptop" (names:
Screen Recording, Camera, Microphone, Accessibility, Input Monitoring). "Switched off or offline" only when there is no `missing`. Booking
another day stays possible. Nothing starts on it: 409 `permissions` (web: `laptops`; Mac: `missing`).

### `asleep`: a laptop that went to sleep (PROTOCOL.md 14)

Every laptop object (the same answers as `missing`) has `"asleep": true` from the laptop's `asleep` call until a `here` signed later
arrives; otherwise no such field. Its `state` is then `not_ready`, and nothing starts on it: 409 `asleep` (web: `laptops`). In a session
snapshot it is also `connected: false`. Words everywhere: "Lab-03 went to sleep". Without the column `LabLaptop.asleep_ms` the answers
outside a session say nothing of it.

## Create links (LA11)

A lab is created only with a **create link**: `<LAB_ORIGIN>/new/#<link>`. It is made for one email address, works once and ends after
7 days. `<link>` is two base64url parts joined by a dot, signed by the server; treat it as opaque. It is in the address's fragment so that it
reaches no server log and no `Referer`: the page sends it only in a body. Never log it or the address.

## `POST /api/labs/link` (anyone allowed): is this link good for me?

`{"link": "<link>"}` → `{"good": true}` or `{"good": false}`. No reason is given. Changes nothing (a `POST`, so that the link is in no address;
it needs `x-greenroom: 1` like any write).

## `POST /api/labs` (anyone allowed): create

`{"name": "Design lab", "link": "<link>"}` (name 1 to 80 characters) → `{"place": "0f…", "name": "Design lab"}`.
403 `{"code": "link", "error": "This link does not work. Ask for a new one."}` without a good link: none, made for another address, already
used (also when that lab was deleted since), ended or changed. The link is looked at before the name.
429 `too_many` when I already own 3 open labs (`error` says so in words).

## `POST /api/internal/lab-create-link` (whoever runs the server): make a link

Header `x-create-secret: <CREATE_LINK_SECRET>`, body `{"email": "ada@example.com"}` → `{"link": "<LAB_ORIGIN>/new/#…", "ends": 1799305200000}`.
404 for a wrong or unset secret and for any other method. 400 for an address that is not of `LAB_EMAIL_DOMAINS`. 503 when `LAB_ORIGIN` or
`LAB_PERMIT_KEY` is not set. `server/lab/create-link.sh <email>` calls it.

## `PATCH /api/labs/:place` (owner): rename

`{"name": "UX lab"}` → `{"place": "0f…", "name": "UX lab"}`

## `DELETE /api/labs/:place` (owner): delete

`{"name": "UX lab"}` → `{"ok": true}`. 409 `name_mismatch` when the name is not the lab's. Its laptops are removed, its bookings cancelled.

## `POST /api/labs/:place/requests` (anyone allowed): ask for, or book, laptops

```json
{"laptops": ["1a…", "2b…"], "days": [{"starts": 1798714800000, "ends": 1798725600000}], "about": "The new sign-up form", "tz": "Europe/London"}
```
- 1 to 20 laptops, 1 to 31 days. Each day is at most 24 hours, ends in the future, starts within a year, and no two overlap.
- `about` at most 1000 characters. `tz` is optional and only words the times in emails.
- The owner and admins are refused: 409 `is_admin` (LA13, above).

Everyone but the owner and admins asks (`taken` times may still be asked for; holding is decided at approval):
```json
{"request": "9c…", "state": "asked", "rows": [{"booking": "3d…", "laptop": "1a…", "starts": 1798714800000, "ends": 1798725600000}], "mail": "sent"}
```
429 `too_many` above 10 waiting requests in one lab.

## `DELETE /api/labs/:place/requests/:request` (own; one booking: also an owner or admin)

**Your own.** `{}` cancels every waiting and held row of the request that has not ended; `{"booking": "3d…"}` cancels that one row.
→ `{"ok": true}`

**Somebody else's (owner or admin).** `{"booking": "3d…"}` is required, and the row must be held (approved, or booked at once) and not yet
started. The person is mailed. → `{"ok": true, "mail": "sent"}`

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | `booking` is not an id |
| 404 | `not_found` | nothing to cancel: no such request or booking; ended, declined or cancelled; not yours and you are not an owner or admin of this lab; somebody else's that is only waiting (decline it); somebody else's without `booking` |
| 409 | `running` | somebody else's booking that is running now: use Free up |

The ids are the `request` and `booking` of a row in `GET …/calendar`.

**Access goes with the booking** (LA9): a booking that is cancelled, freed, given away or on a removed laptop gives nothing from that
moment, and a running session hears it at once.

## `GET /api/labs/:place/mine` (anyone allowed)

```json
{"requests": [{"request": "9c…", "about": "The new sign-up form",
  "rows": [{"booking": "3d…", "laptop": "1a…", "laptopName": "Window desk", "starts": 1798714800000, "ends": 1798725600000, "state": "held"}]}]}
```
Rows that have not ended, `state` `asked`, `held` or `declined`. Soonest first.

## `GET /api/labs/:place/requests` (admin): waiting

```json
{"requests": [{"request": "9c…", "email": "lin@example.com", "name": "Lin", "about": "The new sign-up form", "asked": 1798600000000,
  "rows": [{"booking": "3d…", "laptop": "1a…", "laptopName": "Window desk", "starts": 1798714800000, "ends": 1798725600000, "taken": false}]}]}
```
Oldest first. `taken`: somebody already holds that time.

## `POST /api/labs/:place/requests/:request/approve` (admin)

`{}` approves every waiting laptop as asked. `{"laptops": ["1a…"], "days": [{"starts": …, "ends": …}], "tz": "Europe/London"}`: only these
laptops, and/or other days and hours (they replace the asked ones for those laptops).

```json
{"held": [{"laptop": "1a…", "rows": [{"booking": "3d…", "starts": 1798714800000, "ends": 1798725600000}]}],
 "notHeld": [{"laptop": "2b…", "taken": [{"starts": 1798714800000, "ends": 1798725600000}]}],
 "mail": "sent"}
```
Approving holds the bookings and writes nothing else: the booking is the person's right to those laptops at those times.

200 even when nothing could be held (`held` is `[]`). A laptop is held whole or not at all; one not held stays waiting, and so do laptops
left out. 404 when the request has nothing waiting. 409 `not_waiting` when the asker may no longer use labs.

## `POST /api/labs/:place/requests/:request/decline` (admin)

`{}` or `{"laptops": ["2b…"]}` → `{"ok": true, "mail": "sent"}`. 404 when nothing is waiting.

## `POST /api/labs/:place/schedule` (owner, admin): schedule for somebody

```json
{"email": "sam@example.com", "laptops": ["1a…", "2b…"], "days": [{"starts": 1798714800000, "ends": 1798725600000}], "about": "Onboarding test", "tz": "Europe/London"}
```
`email`: any address of an allowed domain, in the lab or not. `laptops` and `days` as for asking (1 to 20; 1 to 31, each at most 24 hours,
ending in the future, starting within a year, none overlapping). `about` (at most 1000 characters) and `tz` are optional.

Held at once, all of it or none. Nobody asks or approves. The booking makes the person a host of those laptops in those hours (LA9). They
are mailed.

```json
{"request": "9c…", "state": "held", "email": "sam@example.com", "name": "Sam", "scheduledBy": "ada@example.com", "scheduledByName": "Ada",
 "rows": [{"booking": "3d…", "laptop": "1a…", "starts": 1798714800000, "ends": 1798725600000, "scheduledBy": "ada@example.com", "scheduledByName": "Ada"}],
 "mail": "sent"}
```
`name` is `""` for somebody the lab does not know. Scheduling for yourself is allowed: nobody is mailed and there is no `scheduledBy`.

When something is taken, nothing is held:
```json
{"error": "Some of those times are taken.", "code": "taken",
 "taken": [{"laptop": "2b…", "starts": 1798714800000, "ends": 1798725600000, "held": {"name": "Grace", "email": "grace@example.com", "starts": 1798714800000, "ends": 1798722000000}}]}
```
`starts` and `ends` are the time asked for; `held` is the booking in the way, one entry each (absent if it was gone again by the time of
the answer).

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | the email is not of an allowed domain; laptops, days or `about` not as above (`error` says what) |
| 404 | `not_found` | not an owner or admin of this lab; a laptop that is not in it |
| 409 | `taken` | as above |
| 429 | `slow_down` | 60 writes a minute |
| 503 | `not_ready` | the `scheduled_by` column is not there yet |

## `POST /api/labs/:place/requests/:request/give` (owner, admin): give a booking to somebody else

`{"email": "lin@example.com", "tz": "Europe/London"}` (`tz` optional). `:request` is the `request` of any of its rows in `GET …/calendar`.

Moves **the whole booking**, every laptop and every day that has not ended, to the same hours. Rows still waiting for approval stay with
the person who asked. The moved rows get a **new** `request` id (booking ids stay).

```json
{"request": "7f…", "email": "lin@example.com", "name": "Lin", "scheduledBy": "ada@example.com", "scheduledByName": "Ada",
 "rows": [{"booking": "3d…", "laptop": "1a…", "starts": 1798714800000, "ends": 1798725600000, "scheduledBy": "ada@example.com", "scheduledByName": "Ada"}],
 "mail": "sent"}
```
The booking, and with it the access, is now the new person's; the one who had it keeps what their other bookings give. Both are mailed,
except whoever pressed it.

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | the email is not of an allowed domain |
| 404 | `not_found` | not an owner or admin; no held booking of that id that has not ended (waiting, declined, cancelled or over) |
| 409 | `running` | part of it is running now: hosting is handed over inside the session |
| 409 | `same` | it is theirs already |
| 409 | `changed` | somebody else changed the booking at the same moment. Read the calendar again |
| 503 | `not_ready` | the `scheduled_by` column is not there yet |

## `POST /api/labs/:place/requests/:request/change` (owner, admin): change a booking's time or laptops

```json
{"laptops": ["1a…"], "days": [{"starts": 1798801200000, "ends": 1798808400000}], "about": "Onboarding test", "tz": "Europe/London"}
```
`laptops` and `days` as for scheduling: the **whole** booking as it should be now (start from its `whole` in `GET …/calendar`). `about` and
`tz` are optional; without `about` it stays. The person stays the same. `:request` is the `request` of any of its rows.

Replaces every laptop and day of the booking that has not ended. Its own present times are not in the way; anybody else's are. All of it or
none: when the new times cannot be held, the booking stays exactly as it was. The `request` id **stays**; `booking` ids are **new**. Days that
have ended, and rows still waiting for approval, are left as they are. Who scheduled it (`scheduledBy`) stays as it was.

```json
{"request": "9c…", "email": "sam@example.com", "name": "Sam", "scheduledBy": "ada@example.com", "scheduledByName": "Ada",
 "rows": [{"booking": "8e…", "laptop": "1a…", "starts": 1798801200000, "ends": 1798808400000, "scheduledBy": "ada@example.com", "scheduledByName": "Ada"}],
 "mail": "sent"}
```
Access follows the new times. They are mailed, unless they changed it themself (then there is no `mail`).

409 `taken` has `taken` and `held` exactly as `schedule`.

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | laptops, days or `about` not as above; the person may no longer use labs (`error` says what) |
| 404 | `not_found` | not an owner or admin; a laptop that is not in the lab; no held booking of that id that has not ended |
| 409 | `running` | part of it is running now |
| 409 | `same` | nothing is different |
| 409 | `taken` | somebody else has one of those times |
| 409 | `changed` | somebody else changed the booking at the same moment. Read the calendar again |
| 429 | `slow_down` | 60 writes a minute |

## `GET /api/labs/:place/calendar?from=<ms>` (admin)

`from` is the start of the week in the page's time zone.
```json
{"from": 1798416000000, "to": 1799020800000,
 "bookings": [{"booking": "3d…", "request": "9c…", "laptop": "1a…", "starts": 1798714800000, "ends": 1798725600000,
               "state": "held", "name": "Lin", "email": "lin@example.com", "about": "The new sign-up form"}]}
```
`state` `held` or `asked` (draw `asked` as an outline). Bookings that ended more than 14 days ago are not kept on the calendar.

A `held` booking also has `"whole": {"laptops": ["1a…", "2b…"], "days": [{"starts": …, "ends": …}]}`: every laptop and day of its
`request` that has not ended, also outside this week. It is what `give` moves and `change` replaces. Absent on `asked` ones and on a booking that is over.

## `GET /api/labs/:place/laptops` (admin)

```json
{"laptops": [{"laptop": "1a…", "join": "7e…", "name": "Window desk", "kind": "MacBook Pro", "os": "macOS 15.2", "version": "0.1.0",
              "seen": 1798700000000, "online": true, "state": "in_use", "freeAt": 1798725600000, "created": 1798000000000,
              "care": true, "behind": true, "problem": "", "session": false, "battery": 82, "charging": true,
              "requests": [{"verb": "update", "state": "waiting"}],
              "now": {"booking": "3d…", "name": "Lin", "email": "lin@example.com", "mine": false, "starts": 1798714800000, "ends": 1798725600000}}],
 "joining": [{"join": "8f…", "name": "Lins-ThinkPad", "kind": "ThinkPad", "os": "Windows 11", "state": "claimed", "expires": 1798700600000}],
 "newest": "0.1.1"}
```
`joining`: codes typed for this lab that no laptop has been added for yet: `claimed` (waiting for the yes on the laptop) or `refused`.
`now` is absent when nothing is booked now; `mine`: the booking is the reader's own.

- `battery` (0 to 100) and `charging`: what the laptop last reported, only while it is online. Left out when it is offline or
  reports none; `charging` alone may be left out. This list is for the owner and admins; nothing a host or anyone else reads has them.
- `care`: `true` the agent takes requests, `false` it is too old, `null` it has not said yet.
- `newest`: the published agent version, `""` when it cannot be read. `behind`: this laptop's is older.
- `problem`: the first of a permission that is off (`screen`, `camera`, `mic`, `accessibility`, `input`), `update` (the last one failed and it
  is still behind), `disk` (under 5 GB free), `battery` (under 20%, not charging); else `""`.
- `requests`: the ones still `waiting` or `started`.

## `GET /api/labs/:place/laptops/:laptop` (admin): one laptop

```json
{"laptop": {"…": "as above, without requests, battery and charging (they are in health)"}, "newest": "0.1.1",
 "health": {"care": 1, "permissions": {"screen": true, "camera": true}, "battery": 82, "charging": true, "disk_free": 164000000000, "session": false},
 "healthAt": 1798700000000,
 "next": {"name": "Lin", "email": "lin@example.com", "starts": 1798800000000, "ends": 1798810000000},
 "requests": [{"id": "5b…", "verb": "reset", "state": "done", "by": "ada@example.com", "name": "Ada", "asked": 1798690000000,
               "expires": 1798690600000, "started": 1798690005000, "done": 1798690020000, "reason": "", "leftOpen": ["Keynote"]}]}
```
`health` and `next` are `null` when there is none. `requests`: the open ones, then the last 6 finished. `leftOpen` (names of apps a reset
did not quit) is kept in the server's memory for an hour, never stored or logged; with two servers it may be absent.

## Requests to a laptop (LA7)

`verb`: `update`, `restart_agent`, `restart`, `lock`, `sleep`, `reset`. `state`: `waiting`, `started`, `done`, `failed`, `dropped`,
`cancelled`. An update waits 7 days, the others 10 minutes; a started one with no answer in 15 minutes is `failed`, `no_answer`. There are
no timers: rows are settled when they are read.

### `POST /api/labs/:place/laptops/:laptop/care` (admin)

`{"verb": "lock"}` → `{"id": "5b…", "state": "waiting"}`

| Status | `code` | When |
|---:|---|---|
| 400 | `bad_request` | not one of the six verbs |
| 409 | `old_agent` | the agent has not said it takes requests |
| 409 | `no_version`, `newest` | an update: the newest version cannot be read; the laptop already has it |
| 409 | `care_running` | something has started and not finished |
| 409 | `care_waiting` | one update may wait, and one other request |
| 409 | `in_use` | not an update, and somebody else is booked on it now |
| 409 | `session` | not an update, the laptop is online and says a session is running |
| 429 | `too_many` | 20 requests for this laptop in an hour |

An offline laptop is accepted: the request waits for it.

### `DELETE /api/labs/:place/laptops/:laptop/care/:id` (admin): cancel

→ `{"ok": true}`. 409 `started` when the laptop has it, `not_waiting` when it is over; 404 for an unknown id.

### `POST /api/labs/:place/care/update-all` (admin)

`{}` → `{"asked": [{"laptop": "1a…", "id": "5b…"}]}`: one update request for each laptop that is behind and can take one. 409 `no_version`.

## `POST /api/labs/:place/laptops/claim` (admin): the code on the laptop

`{"code": "482913"}` → `{"state": "claimed", "join": "7e…", "name": "Lins-ThinkPad", "kind": "ThinkPad", "os": "Windows 11", "expires": 1798700600000}`

Then read `GET …/laptops` every few seconds: a laptop with this `join` = added; `joining` shows it `refused` = said no on the laptop;
in neither = ran out. 404 `not_found` for a code that is not waiting (counts as a wrong try; 429 `slow_down` after too many).

## A lab laptop stays reachable (LA15)

**Columns (make by hand):** `LabLaptop.stay_off` (BigInt), `LabLaptop.wake_mac` (Varchar 17), `LabLaptop.net` (Varchar 32), `LabCare.target`
(Varchar 32), all optional. Without them the switch cannot be saved (`503 not_ready`) and waking works only through the server that heard the laptops.

- Every laptop object has, while the laptop is there and only when true: `screenOff`, `locked`, `onBattery`.
- For the owner and admins also `stayOnline` (true unless switched off) and, for one that is asleep or offline, `canWake` (another laptop of the
  lab, there, plugged in and on the same network, can send the wake signal). One laptop's page also `waking`: `trying` or `failed` (30 s after the
  signal was sent and nothing heard).
- `PATCH …/laptops/:laptop` `{"stayOnline": false}`.
- `POST …/laptops/:laptop/care` `{"verb": "screen_on"}` (409 `offline`, `screen_on`: it is on) and `{"verb": "wake"}` (409 `awake`,
  `no_helper_laptop`). Both go also during a session, and are not in `requests`. History says "asked".
- The wake address the laptop reports is kept on the server, handed only to the laptop that sends the signal, and never shown or logged.
- A PC (Windows) stays on while plugged in, but cannot turn its screen on from here or wake itself before a booking.

## `PATCH /api/labs/:place/laptops/:laptop` (admin)

`{"name": "Window desk"}` → `{"laptop": "1a…", "name": "Window desk"}`

## `DELETE /api/labs/:place/laptops/:laptop` (admin)

→ `{"ok": true}`. Its bookings that have not ended are cancelled.

## `GET /api/labs/:place/laptops/:laptop/unsent` (admin), `GET /api/labs/:place/unsent` (owner): recordings still on laptops

`{"unsent": 2}`: the finished recordings of web sessions (last 30 days) that have no live copy yet, so are still on that laptop (or on the
lab's laptops). An upload under way counts. Asked when the Remove laptop or Delete lab dialog opens, never on the polled lists. Above
zero, say before the button how many, that they stay on that laptop and will not reach their hosts, and to leave it on until they are
uploaded. Zero: the dialog stays as it is.

## `POST /api/labs/:place/laptops/:laptop/free` (admin)

`{}` → `{"ok": true, "mail": "sent"}`. The booking running now ends now. 409 `not_in_use` when none is running.

## `GET /api/labs/:place/people` (admin)

The owner, then admins, then people asked to be an admin who have no booking (`role: ""`), then the hosts by their next booking.

```json
{"people": [
  {"email": "grace@example.com", "name": "Grace", "role": "owner", "offered": "", "laptops": [], "until": 0, "active": true, "signedIn": true},
  {"email": "kim@example.com", "name": "", "role": "", "offered": "admin", "laptops": [], "until": 0, "active": true, "signedIn": false},
  {"email": "lin@example.com", "name": "Lin", "role": "host", "offered": "", "laptops": ["1a…", "2b…"], "until": 1798800000000, "active": true, "signedIn": true,
   "next": {"request": "9c…", "booking": "3d…", "laptop": "1a…", "starts": 1798714800000, "ends": 1798725600000, "running": false, "state": "held",
            "about": "The new sign-up form", "scheduledBy": "grace@example.com", "scheduledByName": "Grace",
            "whole": {"laptops": ["1a…", "2b…"], "days": [{"starts": 1798714800000, "ends": 1798725600000}]}}}]}
```
- **Hosts:** everybody with a booking that has not ended, who is not owner or admin. `laptops`: all of those bookings'; `until`: the last end.
  Waiting requests do not make a host.
- **`next`:** the running booking, else the soonest. It has what `give`, `change` and cancel need, in the shape of a booking in `calendar`
  (`request`, `booking`, `laptop`, `whole`), plus `running`. A running one cannot be cancelled, given or changed: use `free` on `laptop`.
- Somebody with a booking who is also asked to be an admin is listed with the hosts, with `offered: "admin"`.

## `POST /api/labs/:place/people` (owner): add an admin

`{"email": "lin@example.com", "role": "admin", "name": "Lin"}` (`name` optional) → `{"person": {…as above}, "mail": "sent"}`

They are asked (`offered: "admin"`) and are an admin once they accept. `role: "host"` → 400, "Hosts are not added. Schedule a time for them,
or they ask for one." 403 `owner_only` for an admin; 400 for an email outside the domain; 409 `already` for an admin or somebody already
asked.

## `PATCH /api/labs/:place/people/:email` (owner)

`:email` is URL-encoded. `{"role": "admin"|"owner"|"host"}` → `{"person": {…}, "mail"?: "sent"}`

- `role: "owner"` offers ownership to an admin (409 `not_admin` otherwise). `role: "admin"` on an admin takes an ownership offer back.
- `role: "host"` takes admin, or the offer of it, away. Their bookings stay; `person.role` is `host` when they have one, else `""`.
- 409 `owner`: the owner cannot be changed. 404: not an admin and not asked to be one. 403 `owner_only` for an admin.

## `DELETE /api/labs/:place/people/:email` (admin; an admin: owner)

→ `{"ok": true}`. Their bookings and requests are cancelled and their access ends at once. Also for somebody who is no member but has
bookings. 409 `owner`; 404 when they have neither.

## `POST /api/labs/:place/accept`, `/refuse`, `/leave` (the person)

`{}`. `accept` → `{"role": "admin"}` (accepting ownership makes the old owner an admin). `refuse` → `{"ok": true}`. Both 404 with no offer.
`leave` → `{"ok": true}`: gives up being an admin, and cancels your bookings. 409 `owner` for the owner; 404 with neither.

## `GET /api/labs/:place/history?before=<next>` (admin)

```json
{"items": [{"at": 1798700000000, "who": "grace@example.com", "what": "approved",
            "about": {"person": "lin@example.com", "name": "Lin", "laptops": ["Window desk"], "request": "9c…"}}],
 "next": 1798690000000}
```
Newest first, 50 a page. `next` is absent on the last page. `who` is `""` for something a laptop did itself.

| `what` | `about` |
|---|---|
| `lab_created`, `lab_deleted` | `lab` |
| `lab_renamed` | `lab`, `from` |
| `asked`, `booked` | `request`, `laptops` (names) |
| `cancelled` | `request`; when an owner or admin cancelled somebody else's booking, also `laptops`, `person`, `name` |
| `approved`, `declined` | `request`, `laptops`, `person`, `name` |
| `scheduled` (an admin booked for somebody) | `request`, `laptops`, `person`, `name`, `days` (`[{starts, ends}]`) |
| `given` (an admin moved a booking) | `request` (the new one), `laptops`, `person`, `name` (who has it now), `from`, `fromName` (who had it), `days` |
| `changed` (an admin changed a booking's time or laptops) | `request`, `laptops`, `days` (now), `wasLaptops`, `wasDays`, `person`, `name` |
| `laptop_claimed` (an admin typed its code) | `name` |
| `laptop_added`, `laptop_removed`, `laptop_left` | `laptop`, `name` |
| `laptop_renamed` | `laptop`, `name`, `from` |
| `laptop_freed` | `laptop`, `name`, `person` |
| `care` (`who` asked, or cancelled) | `laptop`, `name`, `verb`, `result` (`asked`, `done`, `failed`, `dropped`, `cancelled`), `reason`? |
| `person_changed`, `person_removed`, `person_left` (`person_added` on old rows only) | `person`, `name`, `role` |
| `role_offered`, `role_accepted`, `role_refused` | `person`, `name`, `role` |

# The laptop agent (LA5)

No account: only the signature. `POST`, JSON, body at most 8192 bytes.

Headers: `x-lab-time` (ms), `x-lab-nonce` (32 hex characters), `x-lab-signature` (base64 of an ASN.1 DER ECDSA P-256 / SHA-256 signature) over

```
greenroom-lab-agent-v1\nlab.example.com\nPOST\n/api/labs/agent/join\n<x-lab-time>\n<x-lab-nonce>\n<hex sha256 of the body bytes>
```
(joined with newlines, no newline at the end; the path is the request's path, without a query). The second line is the host of the server's
`LAB_ORIGIN`, lower case, with no port when it is 443: a request signed for one server is refused by another. A server with no `LAB_ORIGIN`
answers every agent request 503 `not_ready`; it never takes the host from the request. Every answer, errors too, carries `time`
(the server's clock), except a 503.

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | body, key, fingerprint or headers not as described; over 8192 bytes |
| 401 | `clock` | `x-lab-time` more than 5 minutes off |
| 401 | `signature` | the signature does not check |
| 401 | `replay` | this nonce was already used |
| 404 | `not_found` / `expired` | no such laptop / nothing to confirm |
| 429 | `slow_down` | too many calls from this address |
| 503 | `not_ready`, `unavailable` | try again later |

A used nonce is remembered for 10 minutes. Every call but the polls (`live`, `signal`, `joined`) has it written to `LabLiveSlot` too,
so it is refused by every server instance. The polls come every second, so writing theirs would be 3600 rows an hour for each laptop in a
session: they are remembered by the instance that took them. One played again writes nothing new, and what it is answered is of use only with the laptop's key.

## `POST /api/labs/agent/join`

```json
{"key": "<base64 SPKI DER>", "fingerprint": "<hex sha256 of that DER>", "name": "Lins-ThinkPad", "kind": "ThinkPad", "os": "Windows 11", "version": "0.1.0"}
```
`name` 1 to 80 characters, `kind` and `os` at most 80, `version` at most 40. Signed with this key.
→ `{"code": "482913", "expires": 1798700600000, "time": 1798700000000}`. A new `join` replaces the laptop's earlier code.

## `POST /api/labs/agent/joined`

`{"fingerprint": "<hex>"}` → `{"state": "waiting", "time": …}`, `{"state": "expired", "time": …}` or `{"state": "claimed", "lab": "Design lab", "time": …}`

## `POST /api/labs/agent/confirm`

`{"fingerprint": "<hex>", "yes": true}` → `{"laptop": "1a…", "time": …}`; with `"yes": false` → `{"state": "refused", "time": …}`.
404 `expired` when no admin has typed the code, or it ran out (10 minutes from being typed). The same yes sent again answers the same laptop.

## `POST /api/labs/agent/here`

```json
{"laptop": "1a…", "version": "0.1.1", "care": 1,
 "health": {"permissions": {"screen": true, "camera": true, "mic": true, "accessibility": true, "input": true},
            "battery": 82, "charging": true, "disk_free": 164000000000, "session": false, "update_failed": "checksum",
            "waiting": {"count": 1, "bytes": 1234}}}
```
→ `{"state": "linked", "time": …}`, with `"do": {"id": "5b…", "name": "restart"}` when there is something to do, or
`{"state": "removed", "time": …}` (forget the lab). 404 for an id the server does not know: change nothing.

CR39 (a Mac agent): `"mac": 1` says the laptop can let the Lab Mac app in by a permit, `"tls"` is its TLS certificate's SHA-256 (64 lower-case hex) and
`"bonjour"` its Bonjour id (at most 64). All optional; kept in `LabLaptop.tls_fp` and `bonjour_id`. `here` follows `confirm` at once, so `join` does not
carry them.

`care: 1` says the agent takes requests; without it none is ever handed out. Every key of `health` is optional, unknown ones are ignored
and a value of the wrong kind is left out. `disk_free` is bytes. `waiting` (CR33) is the recordings not up yet, `count` 1 to 10000 and their
`bytes`; left out when there are none. It is in the laptop page's `health`. A PC sends only the permissions it has. `update_failed` is one of
`download`, `checksum`, `start`, `newest`, `not_installed`, `no_helper`, `unknown`, `other`.

A request is handed out once, and is `started` from then on. Nothing is handed out while `session` is true or another is started; during a
booking only the booker's own. A removed laptop is given nothing.

**Where the status is kept (CR42).** With `LIVE_CACHE_SEGMENT`, each `here` puts `{seen, health}` in the Catalyst Cache, one key a laptop
(`lap:<laptop>`, 48 hours). The `LabLaptop` row is written only when the laptop was not online before, when the version or anything but
`battery`, `charging` and `disk_free` changed, or when the row is 6 hours old. A put Catalyst did not take, or no segment: the row is written
every time. Everything that says `seen`, `online` or health reads the newer of the two; a miss leaves the row. A laptop removed or gone loses
its key. Nothing about the answers changes.

**Gets.** A process answers from what it last put or got while that `seen` is under 70 seconds old. Past that it gets at most every 30 seconds
for a laptop seen in the last 10 minutes, every 2 minutes for one longer gone, and one get at a time for a laptop. Before a session start
(web or Mac) refuses a laptop as `offline`, it gets afresh.

**Cost per laptop-hour** (`test/laptop-status.test.js`, one lab with one laptop; list prices: get $0.00004, put $0.00006, row select $0.00006,
row update $0.00008). "Watched": the laptops list asked every 10 seconds. "Before": two row updates and one select a check-in, no cache.

| Case | Gets | Puts | Row reads | Row writes | Cost | Before |
|---|---|---|---|---|---|---|
| One server, unwatched | 0 | 60 | 60 | 4 a day | $0.0072 | $0.0132 |
| One server, watched | 0 | 60 | 420 | 4 a day | $0.0288 | $0.0348 |
| Two servers, check-ins alternating, one watched | 60 | 60 | 420 | 4 a day | $0.0312 | $0.0348 |
| Switched off for an hour, watched | 43 | 0 | 360 | 0 | $0.0233 | $0.0216 |

360 of a watched hour's row reads are the list's own, one select for all the lab's laptops: a lab with many shares that cost.

## `POST /api/labs/agent/asleep`

Signed like `here`. `{"laptop"}` -> `{"state": "linked"}` or `"removed"`. The signed `x-lab-time` is kept (`LabLaptop.asleep_ms`); one
signed before a `here` that has already arrived changes nothing. It does not touch `seen` or health and never answers with `do`.

## `POST /api/labs/agent/upload`

A finished recording of a live session going to its host's WorkDrive: [API-live.md](API-live.md), "Uploading".

## `POST /api/labs/agent/did`

```json
{"laptop": "1a…", "id": "5b…", "state": "done"}
{"laptop": "1a…", "id": "5b…", "state": "failed", "reason": "download"}
{"laptop": "1a…", "id": "5b…", "state": "done", "left_open": ["Keynote"]}
```
`state`: `started`, `done`, `failed`, `busy`. → `{"state": "linked", "time": …}`, or `{"state": "removed", "time": …}`. 404 `not_found` for an
id that is not this laptop's; 400 for a bad `id` or `state`.

- A finished request does not change, so a repeat does nothing. One exception: an answer that arrives after `no_answer` counts.
- `busy` (a session is running): an update goes back to `waiting` and **the same `id` is handed out again**, so the agent must not remember
  it as carried out. Anything else is `dropped`, `busy`.
- `left_open`: after a reset only, at most 5 names of 60 characters.

## `POST /api/labs/agent/leave`

`{"laptop": "1a…"}` → `{"state": "removed", "time": …}`

`GET /api/labs/live/laptops` carries `next`: `{"starts","name"}` on a laptop an admin may start on with no booking, when somebody has it within a day.
