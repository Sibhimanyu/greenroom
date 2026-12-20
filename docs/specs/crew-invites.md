# Crew invites and scheduled sessions (I1 to I37)

Status: decided 2026-12-20, contract in `.context/plans/crew-invites.md`. Server and web built on branch `sibhimanyu/crew-v2-inv-server` (this file's I-numbers are what the tests cite). Mac side is a separate branch. Not deployed, not tried against the real Data Store or Catalyst Mail.

## Words
- **Plan** (code name) = a **scheduled session** (what people read; `CrewPlan`). Its own id; never a room code (codes are reused). States: `planned`, `live`, `ended`, `canceled`.
- **Invite**: one person and one role on a plan (`CrewInvite`). The link carries a secret token; the server keeps only its SHA-256.
- **Live**: the plan is bound to a running room (code and session key), by the Mac or on the fly.

## Plans (the owner)
- **I1** A plan belongs to the signed-in account that made it (`owner_id`). Only the owner lists, renames, cancels or invites. Anyone else gets 404, the same as a plan that is not there.
- **I2** A plan has a title (up to 120 characters, control characters removed, blank becomes "Untitled session") and a `plannedAt` time in milliseconds (a positive number, at most two years ahead; blank means now).
- **I3** An owner has at most 50 plans that are `planned` or `live`, and a plan has at most 30 invites that are not revoked.
- **I4** Cancel sets state `canceled` on a `planned` plan and ends its invites' use (the link says "This scheduled session was cancelled"). A live or ended plan cannot be cancelled (409). Cancel twice is fine.
- **I5** Rename changes title and date of a `planned` plan only.
- **I6** `GET /api/plans` lists the owner's plans, newest `plannedAt` first, with their invites. `?upcoming=1` lists only `planned` plans that are not expired and `live` plans. Ended and cancelled plans are left out of `upcoming`.
- **I7** Writes from the web need the `X-Greenroom: 1` header (the same rule as the library); the Mac's device token needs none.

## Invites
- **I8** An invite is an email (checked and lowercased) and a role `operator` or `moderator`. One live invite per email per plan: inviting the same email again updates its role and makes a new link (the old one stops working).
- **I9** The link is `<PUBLIC_ORIGIN>/join/#i=<token>` (PUBLIC_ORIGIN, else the request's own origin). The token is 32 random bytes in hex. Only its SHA-256 is stored, so the link is shown to the owner only in the answer to create or resend.
- **I10** Resend makes a new token and replaces the stored hash: the old link stops working at once. Resend of a revoked or joined-and-ended invite is refused (409).
- **I11** Revoke sets the invite `revoked`: its link says "This invite was withdrawn". A revoked invite that has joined does not remove the person from the room.
- **I12** Mail goes out through Catalyst Mail, from the address in the environment variable `MAIL_FROM`. Subject: "<Owner> invited you to run <title> on Greenroom". The body says in plain words who invited, what, the role, the date and the link. `mail` in every answer is `sent`, `not_set_up` (MAIL_FROM is unset) or `failed` (sending threw). A mail that did not go never fails the invite: the owner copies the link. `send:false` stores `not_set_up` without trying.
- **I13** The invite email is an address, never a person's account: the join step checks the signed-in account's email.

## The invite page (no sign-in to look)
- **I14** `GET /api/invite/<token>` answers `{state, title, plannedAt, ownerName, role, emailHint}` to anyone with a good token. `state` is one of `planned`, `live`, `ended`, `canceled`, `expired`, `revoked`. A token that matches nothing is 404. The answer never carries the full email, a room code or a link. `emailHint` keeps the first letter: `m***@zoho.com`.
- **I15** State order: a revoked invite is `revoked`; a cancelled plan `canceled`; an ended plan `ended`; a `planned` plan more than 7 days after its date, or an invite marked `expired`, `expired`; else `live` or `planned`. A live plan stays `live` until it ends.
- **I16** Expiry is 7 days after `plannedAt` (a plan with no date, 7 days after it was made). The server decides it when asked; nothing runs in the background. Expired invites are marked `expired` when seen.

## Joining
- **I17** `POST /api/invite/<token>/join` needs a signed-in account (cookie with `X-Greenroom`, 401 otherwise).
- **I18** If the plan is not live the answer is 409 `{state, error}` and nothing changes.
- **I19** If the account's email differs from the invite's, the answer is 403 `{error: 'This invite is for m***@…. Sign in with that email, or knock to join.', code: 'wrong_email', emailHint, knockCode?}`. `knockCode` (the room's code for a normal knock) is there only when the room is open. Nothing is admitted.
- **I20** A matching account is admitted with no code and no knock, with the role of the invite, as a crew member whose crew session is already bound to that account (so an operator needs no second sign-in). The answer is the same shape as a cohost join: `{code, id, cohostToken, role, signedIn: true, needsSignIn: false}`.
- **I21** Seats: the 2-operator cap holds. An invited operator who finds both seats taken joins as a moderator and the answer adds `notice: 'Operator seats are full. You joined as a moderator.'` and `requested: 'operator'`. The host can promote them later. If the moderator seats are full too: 409 `{error}`.
- **I22** The same account opening the link again (a reload) is the same crew member: one seat, a new token for the new browser. An invite that has joined stays usable while the plan is live.
- **I23** The invite is marked `joined` (with `joined_at`) on the first join. The Mac sees it in the crew list; `GET /api/plans` also says `joined` for a live plan.
- **I24** Anyone else holding the link (not signed in, or another account) gets the normal knock: the page sends them to the crew page, with the room code filled in only when the plan is live.
- **I25** Join is limited per address like the cohost join (10 a minute) and a wrong token is a miss against the address.

## Starting and ending
- **I26** `POST /api/plans/<id>/start {code}` with `X-Host-Key` (the Mac that hosts that live room, proved the same way as a library save) binds the plan: `session_code`, `session_key` (the room's key), `started`, state `live`. Only the owner, only a `planned` plan that is not expired or cancelled. Starting a plan already live on the same room is fine (a retry). Otherwise 409.
- **I27** `POST /api/plans {title, live:{code}}` with `X-Host-Key` makes a plan and binds it in one call: "Invite" during a live session that has no plan. A room already bound to one of the owner's live plans returns that plan instead of making another.
- **I28** If the host skips a plan and starts another session, the plan stays `planned`: invitees get nothing from the other session. It expires on its date plus 7 days or when cancelled.
- **I29** End session (the library save with `ended`) ends every live plan bound to that room code and key: state `ended`, `ended` time set. Every invite's link then says "This session has ended". A plan whose session ends unexpectedly is ended by the same save when the Mac sends it later; there is no timer.
- **I30** One session per plan. Starting never rebinds a plan that has ended.

## Countdown and what an invitee sees
- **I31** Countdown words, one pure function `countdown(plannedAt, now, state, tzOffsetMin?)` in `plans-rules.js` (the browser's copy is `site/shared/countdown.js`; the Mac mirrors `test/plan-countdown-fixtures.json`, and the server's and the browser's functions both run that file). Calendar days are in the reader's zone. In order: `live` "Live now"; `ended` "Ended"; `canceled` "Cancelled"; already past: up to 12 hours "Due 20 min ago" or "Due 3 hours ago" (under a minute "Due now"), longer "Missed"; 10 minutes or less ahead "Starting soon"; under an hour "In 25 min"; the same calendar day "In 3 hours"; the next calendar day "Tomorrow, 4:00 PM"; later "In N days" (calendar days). The absolute date and time are shown next to it, and pages tick every 30 seconds.
- **I32** `GET /api/plans` also answers `invitedTo`: `[{id, title, plannedAt, ownerName, role, state: 'planned'|'live', inviteState: 'pending'|'joined'}]` for plans other people made whose live invite has the signed-in account's email, still to come or live (not revoked, ended, cancelled or expired), earliest first. `id` is the invite's. `POST /api/plans/invited/<id>/join` (signed in, the invited account only; anyone else 404) is that person's own way in once it is live, with the same answer as the link's join (I17 to I23). The link's token is not needed, since the server does not keep it.
- **I33** When the host removes a crew member who is signed in, any of their `joined` invites on a plan bound to that room becomes `revoked` (marked with `mail_state: 'removed'`, since no column is free). The link and `POST /api/plans/invited/<id>/join` then answer 403 `{error: 'The host removed you from this session.', code: 'removed'}`, and the link page says `revoked`. The host re-invites by making a new invite (a new row and link). Removing someone who did not join by invite changes nothing.

## The Host (owner decision 2026-12-20)
- **I34** Every plan has a Host. It is the planner unless the planner sets another person by email (`host: 'name@x.org'` or `{email, name?}` when creating, and in rename; `''` or `null` clears it; the planner's own email is the same as none). `CrewPlan.host_email` (120), `host_name` (80) and `started_by` (32, the user id of whoever started it); an empty `host_email` means the planner hosts. A plan answer carries `host: {email, name} | null`. A bad address is 400.
- **I35** When a host is set or changed, they get an email: "<Planner> asked you to host <title> on Greenroom", with the date and a link to `<origin>/app/scheduled/`. It fails soft like the invite mail: the answer says `hostMail: 'sent' | 'not_set_up' | 'failed'` (only when a host was set or changed).
- **I36** Who may do what. The planner: everything. The host (a signed-in account whose email is `host_email`): see the plan, **start** it (I26, from the Mac), invite more people, resend and revoke invites. Only the planner edits the title, date or host, or cancels (403 for the host). Changing the host of a live plan is 409. A stranger starting a plan gets 403; any other call on someone else's plan is 404 (I1). Starting records `started_by`, and the host's name is kept from their account if none was typed. `GET /api/plans` adds `hosting: [{id, title, plannedAt, state, ownerName, invites, canStart}]`: plans where I am the host and not the planner, still to come or live (`canStart` says it can be started now). Invite links are never in it.
- **I37** End session ends the live plan bound to the room whoever saved the session (the planner, the host or the starter). If the starter is not the planner, the planner is given Can edit on the saved session (`LibAccess` role `editor`, through `session-access` `share`), since the session is saved under the starter's account.
- Web: the plan editor has a Host field ("You" when empty); the planner's card says "Host: Meera"; Upcoming shows "You're hosting" cards ("Scheduled by <name>", "Start it from Greenroom on your Mac") with the countdown; the Scheduled page lists them with Invite, Resend and Revoke only.

## Data Store (Development, made 2026-12-20)
- `CrewPlan`: owner_id, owner_email, owner_name, title(120), planned_at bigint, state, session_code, session_key(90), started, ended, created, updated, host_email(120), host_name(80), started_by(32).
- `CrewInvite`: plan(32), email(120), role, token_hash(64), state (pending, joined, revoked, expired), invited_by, mail_state, sent_at, joined_at, created.
- Both are in the library store's table list (libstore.js): until a table exists its rows stay in this process's memory.

## Web
- `/join/` (`server/short-link/site/join/`): reads `#i=<token>`, shows the state and waits while `planned` (polls every 15 s, opens itself when live). Signed out: the Greenroom sign-in, then back to the same link. Joining stores `gr.cohost` in sessionStorage exactly as the crew page does and goes to `/cohost/`.
- `/app/` gets a **Scheduled** page (`/app/scheduled/`; `/app/planned/` serves the same page): the owner's scheduled sessions with invites, "Schedule a session", Edit (title, date and time), Invite, Copy link, Resend, Revoke, "Cancel session". The same plans the Mac starts: one `CrewPlan`.
- **Upcoming** (Home and Sessions, under Live now, above the past sessions): cards with the title, date and time, the countdown, the people invited and where each is (Sent, Joined, Email not set up). A person invited to someone else's plan sees it there too: "You're invited as Operator", and Open once it is live. `/join/` shows the same countdown.

## Not covered
Mail deliverability and sender verification (Catalyst console), a notification when someone joins, recurring plans, the Mac's sheets.

## Wording (owner decision)
People read "Schedule a session", "Scheduled" (sidebar, page title, card tag), "Edit", "Cancel session", and "scheduled session" in empty states and errors; mail says "Scheduled for:". Identifiers, routes (`/api/plans`), tables and the `/app/planned/` path keep "plan"; `/app/scheduled/` is the alias used in nav and new links.
