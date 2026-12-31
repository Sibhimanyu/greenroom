# Feedback: crew notes and the written analysis are one section (owner, 2026-12-19)

Status: built on branch `sibhimanyu/crew-v2-feedback`, not deployed. Owner's decision: the crew's **Notes** are renamed **Feedback** everywhere, and merged with the written analysis that was called "Get feedback" / "Feedback settings" / "Feedback ready". Words are in GLOSSARY.md (Feedback). "App feedback" is the Heresay button and is untouched.

## FB1 What changed in the words
Every place a person reads "Notes" or "note" for the crew's timed remarks now says Feedback: the menu bar (Show / Hide Feedback), the feedback bar and its box ("Type feedback, Return to save"), the meeting bar and toolbar cell, the side panel title, the shortcut ("Show or hide feedback"), Settings ("Open feedback when a session starts"), the Stage console's Feedback tab and "Save feedback", the Timeline filter chip and rows, the Sessions card chip ("N pieces of feedback"), the report ("Every piece of feedback", "When the feedback landed"; the analysis section is "Written feedback"), the report's Markdown, the counted-from-feedback pass, the web session page's Feedback tab, Feedback lane, chips and tooltips, and the crew page's Feedback nav item, list, composer ("Write feedback for the crew") and toasts. "Pieces of feedback" is the count word ("3 pieces of feedback"): feedback has no plural.
Left alone on purpose: identifiers, JSON keys, routes, files and the saved shortcut key (`SessionNotes`, `NotesRules`, `CrewNote`, `notes.jsonl`, `/note`, `"notes"`, `notes.srt`, `presentation-with-notes.mp4`), the text the on-device model and the agent are prompted with, version notes in the editor and the invitation note in the share sheet (not crew feedback), and the editor's "On screen" lane (arrows, blur and text; its code name is `.notes`).

## FB2 One section on the Mac session page
The side card's tab row is Timeline, **Feedback**, Transcript, then Takes and clips, Voices, Links as before (`SessionSideTab.feedback`). The Feedback tab (`SessionFeedbackPanel`) has two halves:
- **Written feedback** (top): its state and what the one button does. Not written yet: who writes it and **Get feedback**. Running: a spinner, the step, **Show the steps**. Written: the summary (and a caveat when it describes another take), who wrote it, **Open the report**, **Get feedback again**. Busy or unavailable: the reason. **Feedback settings...** is always there (it opens the same panel as the toolbar's menu item). The toolbar's Get feedback / Report button and the transcript tab's Get feedback stay; they open the same popover.
- **From the crew** (bottom): the count, then the Timeline's list narrowed to feedback entries, with the box to add one. Feedback is also still a filter chip in the Timeline.

## FB3 The web session page
The tab and the timeline lane are named Feedback and hold the crew's feedback. The written analysis is made and kept on the Mac, so the server has nothing of it; the web page says nothing about it (no placeholder, no invented work).

## FB4 Notifications and chips
"Feedback ready" (the Sessions card chip and the Analyse completion) still means the written half exists. The card's count chip says "N pieces of feedback".

## FB5 Not changed
Server ledger and routes (`/note`, `/notes`, `CrewNote`), the crew wire format, saved sessions: nothing migrates.
