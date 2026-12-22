# One session: one row from Scheduled to Ended (S1 to S34)

Status: decided 2026-12-22. Design and owner answers are in `.context/plans/one-session.md` (sections 1, 2 and 8). Contract only: nothing is built yet. Every later phase cites these S-numbers in its tests. Development only.

This replaces the "plan" model of [crew-invites.md](crew-invites.md) (I1 to I49) and the plan parts of [upcoming.md](upcoming.md) (U1 to U11). Where an S-rule says "replaces I26", the old rule is dead; where it says "keeps I8", the old rule stands with "plan" read as "session". ADR: [0007](../adr/0007-one-session-row.md).

## Words
- **Session**: one `LibSession` row (library row). It exists from the moment it is scheduled or started, to its purge. The **session id** is `LibSession.id`.
- **Scheduled**: not started yet, has a planned time. **Visit**: one run of a room, one row. **Missed**: scheduled, never started within 7 days. **Didn't join**: an invite nobody used, read after the session is over. **Not recorded**: it ran, but no take was made.
- **Planner**: who scheduled it. **Host**: who runs it (the planner unless another person is named).
- "Plan", `CrewPlan` and `/api/plans` no longer exist. Say "scheduled session".

## The row
- **S1** The session is the `LibSession` row. There is no `Session` table. `CrewPlan` is retired: only the migration reads it, and it is deleted by hand a week after the migration (owner answer Q4). Replaces I1's "a plan belongs to an account" with "a session belongs to its owner", and the `CrewPlan` table of I-section "Words".
- **S2** The row gains ten columns: `planned_at`, `cancelled`, `planner_id`, `planner_email`, `planner_name`, `host_email`, `host_name`, `zoom_meeting_id`, `legacy_plan`, `host_seen_at` (ms the named host first opened it). `CrewInvite` gains `session` (the `LibSession` id) and it replaces `plan`. Types are in the plan, section 3.4.
- **S3** `planned_at` 0 means an unscheduled (ad-hoc) session. Only a scheduled session shows on Upcoming before it starts. One exception, for invitees only: while an unscheduled session is **live**, somebody invited to it (and not its owner or planner) sees it under Live now in their own Upcoming list (`relation: 'invited'`, `unscheduled: true`, `plannedAt` = when it started). It is never a scheduled item (`state` is `live`, the row's `planned_at` stays 0) and it is gone once the session ends or its host is lost. A scheduled row's `mode` is `stage` or `meeting`; Record cannot be scheduled.
- **S4** Every child table keeps pointing at the session id (`LibAccess`, `LibPackage`, `LibVersion`, `LibRender`, `LibSectionClip`, `YouTubeJob`, `LibGrant`). Sharing, Can edit grants, sections scope, YouTube and cloud copies are unchanged.

## States: derived, never stored
- **S5** One function, `lifecycle.stateOf(row, now)`, is the only place that answers what state a session is in. Nothing stores "live", "planned" or "expired" as a word. Replaces I15's state order, `planStateOf`, `boundRow`, and I16's `expired` write on read.
- **S6** The states: `cancelled` (`cancelled > 0`); `scheduled` (`started == 0`, `planned_at > 0`, now at most 7 days past `planned_at`); `missed` (same, past 7 days); `live`, `notEnded`, `unexpected` (an open row: today's room liveness, 10 minute grace and 12 hour rule); `ended` (`ended > 0`), which reads **Not recorded** when `recorded:false`.
- **S7** Countdown words are formatting only, over the server's state (shared fixtures, renamed `session-countdown-fixtures.json`). Replaces I31's inputs (the plan's state); the words stay.
- **S8** Invite words are derived by `inviteState(invite, sessionState)`: `revoked` (Withdrawn, or Removed), `joined`, and for a pending invite: Invited while the session is scheduled or live; **Didn't join** once it is ended or unexpected; Cancelled; Missed. Nothing writes `expired`. Replaces I15, I16 and I49's stored outcome (I49's words and its "the server decides" stay).

## Ids and visits
- **S9** The session id is the only id used for API paths, invites, the Mac folder link and the change feed's `ids`. `session_key` and the room `code` never identify a session (two visits of a room share them). The old plan id lives on only as `legacy_plan`, for redirects. Invite tokens and the `/join/#i=` link are unchanged (keeps I9).
- **S10** One visit of a room is one row. A room has at most one open row: `sessions.openRowOf(key)` is the newest row with that `session_key`, `ended == 0`, `started > 0`. Everything live (invite join, crew access at join, the console's Invite) finds its session through it.
- **S11** A scheduled session is used by exactly one visit. Ending it ends the session; starting again makes a new ad-hoc row. Keeps I30.
- **S12** An invite on visit 1 never admits anyone to visit 2 of the same room.

## Schedule, start, end, cancel
- **S13** Schedule is `POST /api/library/sessions/schedule {title, plannedAt, host?, mode, zoomMeetingId?}` and answers `{session}`. Title and date rules are I2 (title up to 120 characters, `plannedAt` at most two years ahead); the cap of 50 open scheduled rows is I3; Host is I34 and I35. These I-rules move over unchanged.
- **S14** Start on the Mac is the room save carrying `session`: `POST /api/library/sessions {code, started, title, session}` with `X-Host-Key`, and the roomless form `{key, started, mode, session}` for a Meeting. It attaches to that row only when the row is `scheduled` and the caller is the planner or the host. It fills `code`, `session_key`, `started`, `mode`. A retry with the same code is fine. Replaces I26 (`/api/plans/<id>/start`) and the Mac's `bindChosen`.
- **S15** At start the owner (`owner_id`, `owner_name`, `owner_email`) becomes the person whose Mac runs it, because the cloud copy goes to that person's WorkDrive. The planner keeps `planner_*`, keeps seeing the session, keeps managing invites while it is scheduled or live, and gets `LibAccess` `editor` at start. Before start the owner is the planner. Replaces I37 (access at End) and I1's "only the owner" exception list.
- **S16** An ad-hoc start has no `session` in the body: a new row with `planned_at = 0`, as today. It never shows on Upcoming. Replaces I27 and I43 (the hidden live plan).
- **S17** A roomless Meeting save carrying `zoomMeetingId` attaches to the caller's scheduled row with that `zoom_meeting_id` whose `planned_at` is within 12 hours of `started`. No `session` id is needed.
- **S18** End sets `ended` on the row, by the Mac's save, `endedByServer` or `sweepGone`. Nothing else is ended. Replaces I29, and I37's "ends the bound plan".
- **S19** Cancel: `POST /api/library/sessions/<id>/cancel`, planner only, scheduled only, sets `cancelled = now`. A live or ended session cannot be cancelled (409); cancelling twice is fine. The link says "This scheduled session was cancelled". Cancelled rows show in Past, not in Recently deleted; Delete is the existing trash. Replaces I4.
- **S20** Rename and reschedule are `PATCH /api/library/sessions/<id>` with `baseRev`, and `plannedAt` and `host` only while scheduled. Replaces I5 and I36's host edit.

## Invites, crew, sharing
- **S21** Invites are `CrewInvite` rows with `session = <LibSession id>`. Routes are `POST /api/library/sessions/<id>/invites[/<iid>/resend|revoke]` and `GET /api/library/sessions/<id>/invites -> {invites, canInvite}`; the join is `POST /api/invites/<iid>/join`. Keeps I8 to I14, I17 to I25, I32, I33, I38 to I41, I44 to I48 with "plan" read as "session". Replaces I6 (`GET /api/plans`) and the `/api/plans/*` paths of I26, I27, I42 and I43.
- **S22** The routes `/api/plans/live/<libId>`, `/api/plans/invited/<iid>/plan` and `/api/plans/<id>/start` are gone. Every invite join answer carries `session`, the row id. Invite links already sent keep working (`GET /api/invite/<token>` and `.../join` keep their paths).
- **S23** Who may do what: the owner, the planner and the host manage a scheduled or live session; an operator may invite moderators and presenters (keeps I42). Others get 404. Replaces I1 and I36's plan wording; the writes header rule I7 stands.
- **S24** Crew access at join. When a signed-in person joins the crew (invite join, owner console, or the ordinary code-and-knock join once signed in), the open row gets their `LibAccess` row at once: operator `editor`, moderator `crew`. Fixes audit A1 (a crashed or lost Mac no longer loses crew access). `seedCrew` at End stays as a second pass for names the Mac adds. The hook fires once per person and never for a signed-out crew member.
- **S25** Presenters do NOT get recording access automatically (owner answer to Q1, 2026-12-22). A presenter who joined by invite gets no `LibAccess` row at join. The owner shares per person with the same Share recording as S26. Overrides the plan's section 1.6 line about presenters getting `invited`, and the migration's presenter rule.
- **S26** The session page's People card lists invitees who never joined under "Invited, didn't join" and presenters who joined, each with a per-person **Share recording** (the existing `share` route, Can view). No new column.
- **S27** Meeting sessions have no crew: their invite dialog offers no roles, only "Share recording with" people.

## Zoom and the one list
- **S28** `GET /api/schedule/upcoming` reads scheduled rows (mine, hosting, invited) plus the server's Zoom read. U3's `kind:'plan'` becomes `kind:'session'`; U4, U5, U7, U8 and U9 are unchanged.
- **S29** A Zoom meeting whose id equals a row's `zoom_meeting_id` is one row: the session. Replaces U6's "built and never fed". A recurring meeting links one occurrence (`planned_at`); other occurrences stay plain Zoom rows.
- **S30** An unlinked Zoom meeting shows **Set up**. Set up is `POST /api/library/sessions/schedule {mode:'meeting', zoomMeetingId, title, plannedAt}`: a scheduled Meeting session. Replaces U11's "no Set up button".

## Mac, feed, migration
- **S31** Old Macs: the app goes to 1.17.0 and `MIN_MAC_VERSION` to 1.17.0. A 1.16 Mac gets 426 `update_required` and the Update / Quit screen on `/api/library/sessions`, `/api/schedule/upcoming` and the invite routes; browsers are unaffected. There are no `/api/plans` aliases: removed paths answer 404. Change-feed topics stay; `plans` now means "Upcoming".
- **S32** Development data is converted by `POST /api/internal/migrate-sessions` (`Authorization: Bearer <OPS_TOKEN>`; 404 when unset). Default is a dry run that writes nothing; `?apply=1` writes. It is safe to run twice and deletes nothing. Classes: A scheduled not started, B scheduled then run, C ad-hoc live plan (the "Stage" bug), D bound with no row, E ambiguous (skipped and reported). The report never shows a full email or a token.
- **S33** Open console for people who are not the owner: an invited operator, and the planner once someone else runs the session. The list and the session answer carry `canConsole` for them while it is live, and `POST /api/library/sessions/<id>/console` lets them in as crew through their invite (answer has `invite` and `session`, no `owner`), so the 2-operator cap (I21, moderator fallback), Remove (I33) and rejoining hold. The planner's own operator invite is made the first time they open it; after the host removes them they are refused. Moderators keep Join as crew; Can edit alone gives no seat.
- **S34** A new `planned_at` or a cancel emails the host (when somebody else) and everyone whose invite is not withdrawn, one mail per address, never the person who did it. Sent after the answer (`emailing: n` counts them); before each mail the row is read again, so an older time, a started or a cancelled session sends no stale news. The invite link is unchanged: the button opens Upcoming. A host set in the same edit gets only the host mail. A changed name alone, and a missed session, mail nobody. The Mac asks before it cancels.

## Not changed
Invite mail order and permission (I38 to I41), token hashing and resend limit (I9, I10, I45), the 2-operator seat cap and moderator fallback (I21), the join rate limit (I25), the one pending list (I46 to I48), Can edit grants, sections scope, YouTube and cloud copies.
