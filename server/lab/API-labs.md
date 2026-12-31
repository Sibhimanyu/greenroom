# `/api/labs`: the requests and answers

Spec: `docs/specs/lab-admin.md` (LA4, LA5). All sample data is made up. Times are milliseconds since 1970. Ids (`place`, `laptop`, `booking`,
`request`, `join`) are 32 hex characters. A key marked `?` may be absent.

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
| 403 | `owner_only` | an admin trying something only the owner may |
| 404 | `not_found` | no such lab, request, laptop or person; or not yours to see (every admin route for a non-admin) |
| 405 | `method` | wrong method |
| 409 | `taken`, `name_mismatch`, `owner`, `already`, `not_admin`, `not_in_use`, `not_waiting`, `running` | see the route |
| 429 | `slow_down`, `too_many` | rate limit (60 writes a minute a person; wrong laptop codes), or too many of something |
| 503 | `not_ready`, `unavailable` | the server's tables are not there, or it could not check the sign-in |

`mail` in an answer is `"sent"` or `"not_sent"`. It is absent when there was nobody to mail. The action is done either way.
Roles are `"owner"`, `"admin"`, `"host"`, or `""` for none. `offered` is `"admin"`, `"owner"` or `""`.
A member's `laptops` is a list of laptop ids; `[]` means all. `until` is 0 for no end date.

## `GET /api/labs` (anyone allowed)

```json
{"me": {"email": "ada@example.com", "name": "Ada Lovelace"},
 "labs": [{"place": "0f…", "name": "Design lab", "role": "host", "offered": "", "until": 1798800000000,
           "laptops": [{"laptop": "1a…", "name": "Window desk", "kind": "MacBook Pro", "state": "free", "freeAt": 0, "allowed": true},
                       {"laptop": "2b…", "name": "Corner", "kind": "ThinkPad", "state": "in_use", "freeAt": 1798725600000, "allowed": false}]}],
 "offers": [{"place": "0f…", "name": "Design lab", "role": "admin", "by": "grace@example.com"}]}
```
- Every open lab is listed, whatever my role. `until` is 0 when I have no role. A role that has ended reads as `""`.
- `state`: `free`, `in_use` (booked now) or `not_ready` (not seen for 3 minutes). `freeAt`: when the bookings running now end, else 0.
- `allowed`: I may use this laptop now: my role covers it, or a booking of mine on it is running (then `role` may be `""`). No names of people and nothing about what is tested.

## `POST /api/labs` (anyone allowed): create

`{"name": "Design lab"}` (1 to 80 characters) → `{"place": "0f…", "name": "Design lab"}`. 429 `too_many` when I already own 3 open labs (`error` says so in words).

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

A host, admin or owner with no end date, asking only for laptops their role covers, holds the time at once:
```json
{"request": "9c…", "state": "held", "rows": [{"booking": "3d…", "laptop": "1a…", "starts": 1798714800000, "ends": 1798725600000}]}
```
or nothing is held and the answer is 409:
```json
{"error": "Some of those times are taken.", "code": "taken", "taken": [{"laptop": "1a…", "starts": 1798714800000, "ends": 1798725600000}]}
```
Everyone else asks (`taken` times may still be asked for; holding is decided at approval):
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
Approving never changes the row of somebody who has access now: the held booking is their right to those laptops at those times. Somebody
without access becomes a host of exactly these laptops until the last booking ends.

200 even when nothing could be held (`held` is `[]`). A laptop is held whole or not at all; one not held stays waiting, and so do laptops
left out. 404 when the request has nothing waiting. 409 `not_waiting` when the asker may no longer use labs.

## `POST /api/labs/:place/requests/:request/decline` (admin)

`{}` or `{"laptops": ["2b…"]}` → `{"ok": true, "mail": "sent"}`. 404 when nothing is waiting.

## `GET /api/labs/:place/calendar?from=<ms>` (admin)

`from` is the start of the week in the page's time zone.
```json
{"from": 1798416000000, "to": 1799020800000,
 "bookings": [{"booking": "3d…", "request": "9c…", "laptop": "1a…", "starts": 1798714800000, "ends": 1798725600000,
               "state": "held", "name": "Lin", "email": "lin@example.com", "about": "The new sign-up form"}]}
```
`state` `held` or `asked` (draw `asked` as an outline). Bookings that ended more than 14 days ago are not kept on the calendar.

## `GET /api/labs/:place/laptops` (admin)

```json
{"laptops": [{"laptop": "1a…", "join": "7e…", "name": "Window desk", "kind": "MacBook Pro", "os": "macOS 15.2", "version": "0.1.0",
              "seen": 1798700000000, "online": true, "state": "in_use", "freeAt": 1798725600000, "created": 1798000000000,
              "now": {"booking": "3d…", "name": "Lin", "email": "lin@example.com", "starts": 1798714800000, "ends": 1798725600000}}],
 "joining": [{"join": "8f…", "name": "Lins-ThinkPad", "kind": "ThinkPad", "os": "Windows 11", "state": "claimed", "expires": 1798700600000}]}
```
`joining`: codes typed for this lab that no laptop has been added for yet: `claimed` (waiting for the yes on the laptop) or `refused`.
`now` is absent when nothing is booked now.

## `POST /api/labs/:place/laptops/claim` (admin): the code on the laptop

`{"code": "482913"}` → `{"state": "claimed", "join": "7e…", "name": "Lins-ThinkPad", "kind": "ThinkPad", "os": "Windows 11", "expires": 1798700600000}`

Then read `GET …/laptops` every few seconds: a laptop with this `join` = added; `joining` shows it `refused` = said no on the laptop;
in neither = ran out. 404 `not_found` for a code that is not waiting (counts as a wrong try; 429 `slow_down` after too many).

## `PATCH /api/labs/:place/laptops/:laptop` (admin)

`{"name": "Window desk"}` → `{"laptop": "1a…", "name": "Window desk"}`

## `DELETE /api/labs/:place/laptops/:laptop` (admin)

→ `{"ok": true}`. Its bookings that have not ended are cancelled.

## `POST /api/labs/:place/laptops/:laptop/free` (admin)

`{}` → `{"ok": true, "mail": "sent"}`. The booking running now ends now. 409 `not_in_use` when none is running.

## `GET /api/labs/:place/people` (admin)

```json
{"people": [{"email": "grace@example.com", "name": "Grace", "role": "owner", "offered": "", "laptops": [], "until": 0, "active": true, "signedIn": true},
            {"email": "lin@example.com", "name": "", "role": "host", "offered": "admin", "laptops": ["1a…"], "until": 1798800000000, "active": true, "signedIn": false}]}
```

## `POST /api/labs/:place/people` (admin; `"role": "admin"`: owner)

`{"email": "lin@example.com", "role": "host", "laptops": [], "until": 0, "name": "Lin"}` (`laptops`, `until`, `name` optional)
→ `{"person": {…as above}, "mail": "sent"}`

With `"role": "admin"` the person is a host at once, with `offered: "admin"` until they accept.
400 for an email outside the domain. 409 `already` for somebody who has access now.

## `PATCH /api/labs/:place/people/:email` (admin; anything about an admin or an offer: owner)

`:email` is URL-encoded. Body: any of `{"role": "host"|"admin"|"owner", "laptops": [], "until": 0}` → `{"person": {…}, "mail"?: "sent"}`

- `role: "admin"` offers admin (`mail`). `role: "owner"` offers ownership to an admin (409 `not_admin` otherwise) (`mail`).
- `role: "host"` makes an admin a host, or takes an offer back.
- 409 `owner`: the owner cannot be changed. Taking laptops or time away cancels the bookings the row gave and no longer does; a booking
  approved beyond the row stands.
- `laptops` and `until` of an admin are not used (all, no end): 400.

## `DELETE /api/labs/:place/people/:email` (admin; an admin: owner)

→ `{"ok": true}`. Their bookings are cancelled. 409 `owner`.

## `POST /api/labs/:place/accept`, `/refuse`, `/leave` (the person)

`{}`. `accept` → `{"role": "admin"}` (accepting ownership makes the old owner an admin). `refuse` → `{"ok": true}`. Both 404 with no offer.
`leave` → `{"ok": true}`; 409 `owner` for the owner; 404 when not a member.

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
| `laptop_claimed` (an admin typed its code) | `name` |
| `laptop_added`, `laptop_removed`, `laptop_left` | `laptop`, `name` |
| `laptop_renamed` | `laptop`, `name`, `from` |
| `laptop_freed` | `laptop`, `name`, `person` |
| `person_added`, `person_changed`, `person_removed`, `person_left` | `person`, `name`, `role` |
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

`{"laptop": "1a…", "version": "0.1.0"}` → `{"state": "linked", "time": …}` or `{"state": "removed", "time": …}` (forget the lab).
404 for an id the server does not know: change nothing.

## `POST /api/labs/agent/leave`

`{"laptop": "1a…"}` → `{"state": "removed", "time": …}`
