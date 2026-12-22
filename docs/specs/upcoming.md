# One Upcoming

> **Superseded in part 2026-12-22 by [one-session.md](one-session.md) (S28 to S30).** Upcoming reads scheduled library rows, `kind:'plan'` becomes `kind:'session'`, Zoom meetings link by `zoom_meeting_id` (U6 is fed) and an unlinked Zoom meeting gets Set up (replaces U11). U4, U5, U7 to U9 stand. Not built yet.

Everything in Greenroom is a session. A Zoom meeting run through Greenroom is a **Meeting** session; Stage mode is a **Stage** session, and only Stage has crew. The Upcoming list shows both, by time, in one place. Internally the kinds stay `plan` (Stage) and `zoom` (Meeting).

U1. There is no separate Scheduled page. The web sidebar and tab bar have Home, Sessions, Shared with me (and Account). `/app/scheduled/` redirects to `/app/sessions/#upcoming`.
U2. Sessions shows Live now, then Upcoming, then the past. The Upcoming header carries "Schedule a Stage session" (it opens the existing schedule page, `/app/planned/`, where a Stage session is made and its crew invited).
U3. `GET /api/schedule/upcoming` (signed in: the web cookie, or the Mac's device token) answers `{items, zoom}`. `items`, sorted by `start` (ms): `{kind:"plan"|"zoom", id, title, start, end?, zoomMeetingId?, recurring?, joinUrl?}`; plan items also carry `relation` (`owner` | `hosting` | `invited`) and the same fields `/api/plans?upcoming=1` gives (state, invites, host, ownerName, role, canStart). Never a `start_url` or host key.
U4. Zoom meetings come from the person's own Server-to-Server app (ConnectionVault, service `zoom`: account id, client id, client secret), read by the server, so the list is fresh with the Mac off. Token from `account_credentials`, then `users/me/meetings?type=upcoming&page_size=100`. Scheduled (type 2) and recurring with a fixed time (type 8) only; no-fixed-time and personal-room meetings are left out.
U5. A recurring meeting is one row: its next occurrence (its own details call lists the occurrences; at most 10 are asked per refresh). Meetings that have ended are dropped.
U6. A plan whose `zoomMeetingId` equals a Zoom meeting's id is one row (the plan). Today plans do not store a Zoom meeting id, so nothing merges yet; the rule is built and tested for when they do.
U7. The Zoom part is cached per user for 2 minutes; the Zoom token until it expires (minus a minute). A cached answer carries its status.
U8. `zoom.status`: `ok`; `not_set_up` (no saved app, a removed one, or fields missing); `broken` with a plain `message` (keys refused, scope missing, saved app unreadable, server has no vault key, Zoom not answering). Plans are listed whatever the Zoom status is.
U9. Nothing secret is logged or answered: no keys, no token, no `start_url`. Errors log their kind only. `joinUrl` is kept only for https zoom.us, zoom.com or zoomgov.com addresses.
U10. Web Stage rows show as today (state, countdown, crew chips, hosting, invited) and carry a "Stage" tag.
U11. Web Meeting rows show title, time, the tag "Meeting · Zoom" and "Start on your Mac". No crew, no Set up button (crew for meetings is not built).
U12. `not_set_up` is one quiet line under the list: "Add your Zoom app on your Mac to see your Zoom meetings here." `broken` shows its message. With nothing coming up the section says "Nothing coming up." and keeps the Schedule link.
U13. Mac: Home's My Meetings, signed in, lists the account's Stage sessions (own and hosting, planned or live) from the same route, interleaved by time with the Zoom meetings the Mac reads itself. The personal room stays pinned first; a meeting with no time goes after the timed ones.
U14. A Stage row is tagged "Stage" and is not a pick: Start keeps working on Zoom meetings exactly as before; a Stage session starts from its own offer.
U15. A Stage session linked to a Zoom meeting the Mac lists is one row: the meeting stays (Start works on it).
U16. Signed out, or the route failing, the list is exactly what it was.

No new Catalyst table or column.
