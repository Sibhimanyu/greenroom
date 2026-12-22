# One session is one library row

A session is the `LibSession` row, from the moment it is scheduled (or started) to its purge. Invites, crew access, sharing, recordings and YouTube all hang off that one row. The separate "plan" record (`CrewPlan`) is retired.

Before this, one real session lived in three places: a plan (the schedule and the invites), the live room (crew, stage, questions) and the library row (recording, sharing, YouTube). They drifted apart. A live invite made a phantom "Stage" scheduled session, invites stayed "Pending" after the end, "Live now" went stale, and crew who joined lost the recording when the Mac crashed, because their access was written only at End.

We reused `LibSession` rather than add a `Session` table because it already exists from the start of every session, seven child tables already point at its id, the Mac's session folder links to it, and trash, rename, purge and the change feed already work on it. A new table would mean re-pointing all of that. The schedule costs nine columns on the row and one (`session`) on `CrewInvite`.

State is derived from the row's times by one function, `lifecycle.stateOf`, and never stored. That removes the "plan says live, row says ended" bug class. Crew get access when they join, not at the end. Presenters do not get the recording automatically; the owner shares per person (owner answer, 2026-12-22). Old Macs are refused with the existing Update screen; there is no compatibility mode. Development data moves by a dry-run-first migration script that deletes nothing.

Rules: [one-session.md](../specs/one-session.md). Supersedes the plan model of [crew-invites.md](../specs/crew-invites.md) and [upcoming.md](../specs/upcoming.md).
