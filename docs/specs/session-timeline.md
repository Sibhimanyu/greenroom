# The session timeline (web session page)

Status: built 2026-12-19 on branch `sibhimanyu/crew-v2-timeline`, not deployed. Owner's ask: "when previewing the video on the website I should be able to see the questions, notes, clips, timeline and everything. Clicking should jump to that section. The timeline should be powerful and take all cases: a question could be part of a clip or the other way around, a note can come and go, instances vs sections."

Page: `/app/session/?id=<id>` (`server/short-link/site/app/session/session.js` + `timeline.js`; accounts.md A5 to A7 is the page around it). All decisions are pure functions in `app/rules.js` (tests `server/questions/test/app-rules.test.js`).

## T1 The timeline under the video
Full width of the video column. A ruler (round ticks), a playhead that follows playback, hover time, press and drag on the ruler or an empty stretch of a lane to scrub (the video moves without starting). Lanes: Clips, Questions, Feedback (the crew's notes, renamed 2026-12-19: docs/specs/feedback.md), Reactions (a heat strip). Ranges are bars, points are pins. Marks that overlap in a lane stack into rows (`packRows`), a pin takes 16 px of room so close pins do not cover each other. Lane switches hide a lane. Fit / zoom in and out around the playhead, horizontal scroll for long sessions (`zoomView`, no closer than 10 s). The real video length (`<video>` or YouTube) sets the clock once known; until then the recording's length, then the last mark.

## T2 Selecting, both ways
Click a mark: the video jumps there and plays, the mark is selected, the matching list row highlights and scrolls into view. Click a list row: the same, and the timeline scrolls to it. The list runs in the video's order; a row with only a time of day goes after the last placed row that had happened by then. One row is lit at a time: the picked one, until the video plays on to another row, then the one playing. A selected range shows "Play this section" (start to end, then the video pauses, within a quarter second) and "Jump to". Keys with the timeline focused: Left/Right or J/L step between items, Space or K play and pause, + and - zoom, 0 fits, Esc clears. The list tabs: Timeline (everything), Clips, Questions, Feedback, Messages, Reactions.

## T3 What has a place in the video, and the data behind it
Nothing is placed by guessing. Video time comes from the recording's own clock (seconds from the first frame, pauses removed):
- **Notes**: `take` (already stored), and a new optional `takeEnd`. A note without `take` was written when nothing recorded, so it is unplaced ("Written when nothing was recording"), never mapped from the wall clock.
- **Clips**: the Mac sends them (`startMs`/`endMs` of `SessionClip`, as seconds, and when the key was pressed).
- **Questions**: the Mac's question log (`<take>.questions.json`, stage-questions Q2) says when each was asked, when it was on screen (each time, with an open end if it was up when the take ended) and when it was answered. A question the Mac did not log can be placed by its wall-clock time only if the recording's start AND its pauses are known (`wallToVideo`); the Mac does not send pauses, so such a question stays unplaced with its time of day.
- **Reactions**: buckets already carry `take`; a bucket without one is counted apart ("3 reactions came when nothing was recording").
- A mark past the end of the real video is unplaced ("past the end of the video").
Unplaced items stay in the lists, with their clock time and one line saying why.

Wire: `POST /api/library/sessions` takes an optional `recording` object (`appsail/timeline-rules.js` `cleanRecording`: at most 100 clips, 300 questions, 20 shows each, 60,000 characters); stored as JSON text in `LibSession.timeline`; `GET /api/library/sessions/<id>` returns it as `recording` (null when none) and every note gets `takeEnd` (null when none). The Mac builds it at End session (`RecordingFactsRules`, `CoordinatorController+RecordingFacts.swift`) from the session folder's first recording. Not sent: pauses, the recording's length. A session with several takes tells the page about the first take only.

**Through edits (2026-12-20, docs/specs/time-maps.md):** the times above are on the take clock. The video shown may be a render or an export with cuts, speed or joins, so every mark is looked up in the video's time map (`buildModel(d, {map})`) before it is drawn or jumped to. A moment the video cut shows in the lists as "Cut from this version." with "Watch in the recording"; an old edit with no map is shown faded with a warning.

## T4 Relations (`relations`, `relationChips`)
A range holds a pin when the pin is inside it, and another range when that one lies wholly inside it; two ranges that only partly cover each other "overlap". Ranges are clips, the times a question was on screen, and notes with an end. Any mark of an item counts. The list rows and the selection card show chips: "In clip 2", "While “…” was on screen", "During note “…”", "Holds 2 questions, 1 note", "Overlaps clip 3"; a chip selects the other item.

## T5 Notes that come and go (sections)
`takeEnd` makes a note a section. In the crew console a note's author (or the host) sees "Ends now" while the Mac is recording (in the note's tools, and in the phone's note sheet): `POST /api/cohost/<code>/note/<id> {cid, end: true}`; the server sets `takeEnd` from its own take clock (never before the note's start); refused with 409 when the note has no take time or nothing records. `end: false` takes it back ("Open again"). Not an edit: `editedAt` and the words stay. Stored in `CrewNote.end_s`, written only for a note that has an end.

## T6 Responsive
Under 1024 px the timeline sits below the video in one column. Phones and touch screens: 44 px lane rows and targets, pins 44 px wide, the clock readout hidden.

## T7 Tokens
Lime (`--green`) is a fill (clips, heat); text on it is `--on-green`; green text is `--green-text`; amber (`--warn-text`) marks questions and the "why" lines. Selection is an ink outline. No new colours.

## T8 Demo
`/app/session/?id=302#demo` (the 90 second sample clip) and `id=101` (a long YouTube video, scaled 48 times): overlapping clips, a question inside two clips, a note section spanning a question, point notes, a question on screen twice (the second time open-ended), reactions, a note written when nothing recorded, a question asked before the recording.

## T9 Data Store changes (made by hand; until then the page shows what the server holds in memory, or nothing)
- `LibSession`: add `timeline`, Long Text. Without it the session still saves; clips and question spans are lost.
- `CrewNote`: add `end_s`, Big Int, nullable (seconds). Without it only the version of a note that gets an end stays in memory (`stored: "memory"`); every other note is unaffected.

## Not done / untested
Notes keep whole seconds (`ledger-rules.js:76`).
Pauses and length are not sent by the Mac, so wall-clock placement never applies today. Several takes: only the first. The drag-to-pan of a zoomed ruler is the scroll bar or a trackpad. Untested against live YouTube (the demo's YouTube player needs the network). The Mac code was built and unit-tested, never launched.
