# Questions: the flow, and questions on the recording's timeline

Owner, 2026-12-16. Extends stage-mode.md S9. Status: Q1 to Q4 built (the flow, the log and its reading, the editor lane, the session timeline, the report, the console and the co-host page); not yet tried in a live session.

## Q1. The flow

Built: `QuestionsCardRules` (pure, `QuestionsCardRulesTests`) and, for the co-host page, `Rules.questionCard` in `server/short-link/site/cohost/rules.js` (tested in `server/questions/test/cohost-page.test.js`). Reopen and Undo are the actions `reopen` and `restore` (`QuestionsRules.changes`, `QuestionLogRules`).

A question is in one of two piles, **Open** or **Answered**. Being on screen is a state of an open question, not a third pile.

| Where it is | What the host can do | Where it goes |
|---|---|---|
| Open | Show on screen, Reply, Mark answered, Delete | on screen / stays / Answered / gone |
| Open, on screen now | Answered, Hide | Answered (and off the screen) / back to its place in Open |
| Answered | Reopen, Show again, Delete | Open / Open and on screen / gone |

- Q1.1 Only one question is on screen. Showing another puts the first one back in Open; it is not marked answered.
- Q1.2 Delete has no "are you sure": the row goes and an Undo is offered for a few seconds.
- Q1.3 A private reply never changes the pile.
- Q1.9 (owner, 2026-12-16) The host and co-hosts can edit a question's words before or while it is shown (fix spelling, change words they do not like): an Edit control on every row (Open, On screen, and in the menu of Answered ones) turns the words into a field; Return saves, Esc cancels, empty is refused and the field stays. The new words ARE the question: the room card, the recording's card, the Mac card, the co-host list and the audience's own list all show them (`POST /question/:id/edit {text}`, cleaned and limited like asking; co-host action `editQuestion {questionId, text}`). The Mac's question log keeps the old words (Q2.9); the service keeps no copy and no flag, so "Edited" on a row is shown only for edits this Mac saw.
- Q1.4 Service statuses are unchanged: `new` = Open, `shown` = Open and on screen, `answered` = Answered, `hidden` = deleted.

## Q2. What is kept, and how

The take keeps a **question log**: what happened to questions and when, on the recording's own clock. It is a log of facts, never a
list of states, so nothing is lost when a question is shown twice, reopened, or still on screen when the recording stops.

- Q2.1 Files beside the take, like chat and reactions: `<take>.questions.jsonl` (one line appended per event while recording, so a crash
  keeps everything up to that moment) and `<take>.questions.json` (`{"version":1,"events":[...]}`) written at stop.
- Q2.2 An event: `t` (seconds into the recording, pauses removed, the notes' and chat's clock), `at` (ISO 8601 time of day), `event`, `id`
  (the question's), and only what that event needs: `text`, `name`, `by` (Host, or the co-host who did it), `end`.
  Events: `asked`, `shown`, `offScreen` (`end`: `answered`, `hidden`, `replaced`, `deleted`), `answered`, `reopened`, `replied`, `deleted`, `restored`.
- Q2.3 A new recording starts by writing the questions already open (`asked` with `before: true`, t 0), and `shown` at 0 for the one on screen. So
  each take is complete on its own, also the second take of a session.
- Q2.4 With no recording running nothing is logged (there is no timeline to be on). The live list is the service's.
- Q2.5 Reading: one pure `QuestionTrack` turns the log into, per question: asked at, the spans it was on screen (an open span ends at the take's
  end), the time it was answered (the last `answered` not followed by `reopened`), whether it was deleted.
- Q2.6 **Notes and questions overlap freely.** They are separate files on the same clock, and neither points at the other. "This note was taken
  while that question was on screen" is worked out from the times when it is shown, so editing or deleting one never breaks the other.
- Q2.7 Private replies: the log keeps that a reply was sent and when, never its words (a session folder gets shared).
- Q2.9 An edit is the event `edited` (`text` = the new words, `was` = the old, `by` = who). `QuestionTrack` reads the latest words as the question's text and keeps the first (`originalText`) and when it was edited (`editedAt`). Edits from a co-host are logged too, because the log is written wherever the list changes.
- Q2.8 An older reader ignores the file; a take without it simply has no Questions lane.

## Q3. Where it shows

Built, 2026-12-16: `QuestionLog.swift`, `QuestionLogRules.swift` (`events(from:to:by:)`, `seed`, `completing`, reopen/restore changes), `QuestionTrack.swift` (+ `QuestionWords`),
recorded through `QuestionsService.setQuestions` (the one place its list is replaced) into `SessionRecorder.appendQuestionEvents`. A press is logged at once (the card is on the
recording at once); a call the service refuses is read back as a roll-back and that is logged too, so the log says what the picture showed. Q3.1 `QuestionLaneRules.swift`,
Q3.2 `SessionTimelineRules` (`.question`, `duringQuestion`), Q3.3 `ScreenroomReport` / `QuestionWords.reportLines`.

- Q3.1 Editor: a **Questions** lane on the one clock, between Clips and Video. A bar per time on screen; the moment it was answered is a tick at the bar's
  end (or a lone tick for one answered without being shown). Two bars never overlap (Q1.1). Click selects the stretch, like a clip. It follows
  cuts, speed and joined takes exactly as Clips do. No questions: no lane.
- Q3.2 Session page timeline: one entry per question with its time, words, name and "Answered 12:48"; a Questions filter chip beside Notes and Clips. Click jumps
  to when it came on screen (or was answered). A note taken while a question was on screen says so quietly.
- Q3.3 The report and its exports list questions with their times, where they already list notes. Deleted questions are left out everywhere.

## Q4. The console (and the co-host page, the same flow)

Built: `App/UI/StageConsole/QuestionsCardView.swift` draws `QuestionsCardRules.Card`; the page `server/short-link/site/cohost/cohost.js` draws `Rules.questionCard`. Q4.8 uses `Collapse.animation` (nothing under Reduce Motion). The answered moment is kept by `QuestionMoments` (the take's clock from `SessionRecorder.questionClock`, else the time the Mac saw it). The Questions card takes the column's height; folded Notes (no take) are only as tall as their title, right under it.

- Q4.1 Header: "Questions", an **Add** button, and a menu for the rest (Everyone sees all questions, Copy link, Start fresh).
- Q4.2 **Add** opens a text box in place, focused; Return adds it and keeps the box open for another; Esc closes it. Added questions say "You".
- Q4.3 **Open 3 / Answered 5**: a two-part switch under the header with live counts.
- Q4.4 The question on screen is pinned on top of Open, marked "On screen", with how long it has been up, and two buttons: **Answered** (the main one) and **Hide**.
- Q4.5 Other rows: the words (all of them on click when long), who and how long ago, votes only while people can vote, then **Show** and **Reply**, and a "..." menu with
  Mark answered and Delete. A sent reply shows under the words.
- Q4.6 Answered rows are quiet: the words, who, "Answered 12:48" (recording time, or the time of day when not recording), and a "..." menu with Reopen, Show again, Delete.
- Q4.7 Order: newest first; by votes only while "Everyone sees all questions" is on, with a Top / New choice that shows only then. Answered: latest answered first.
- Q4.8 A question moving between piles animates out of the way (house motion; a plain change with Reduce Motion).
