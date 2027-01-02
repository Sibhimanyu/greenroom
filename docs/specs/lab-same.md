# Web and Mac: one Lab

The owner, 2027-01-02: "The Mac app and the web app should act the same. I keep telling you that." This comes before every other Lab spec.

## Rule
- Same pages, controls, words, order, states, limits and results, and the same place for recordings. A person who knows one knows the other.
- No feature is done while only one of them has it. Each is specified once, drawn once, and built for both. Nothing is put off for one of them without the owner saying so for that very thing.
- Neither is released or deployed while a row below is open, unless the owner says yes to that release knowing the open rows.
- Before each release both are rendered side by side, page by page, and this list is checked against the code, not from memory.

## Times of day (owner, 2027-01-02: "no railway time, only a 12-hour cycle")
- Every time of day a person reads or picks is 12-hour with AM or PM, whatever the computer's own setting: "8:00 PM", "4:00 PM to 8:00 PM", "Mon 4 Jan, 9:30 AM". Website, Mac app, the laptop's window, emails, reports, exported pages.
- Form: no leading zero, always minutes, a space, capitals, never broken over two lines. Noon is 12:00 PM, midnight 12:00 AM; a day's end is "midnight", never 24:00.
- Time fields and lists for booking, opening hours and limits are 12-hour too. A browser's own time field follows the computer's setting, so it is not used.
- One function for it in each of the website, the server, and the Mac app. Stored and sent values stay as they are.
- Not times of day, so unchanged: lengths ("3 h 33 min"), a recording's clock (1:02:33), subtitles, log lines and times inside technical files.
- New names made from a time use the 12-hour form (with a dot where a file name cannot hold a colon). Names already given stay.

## Settled differences (2027-01-02, after comparing page by page)
Where the two differed and no spec said which, both now do this:
- **Several laptops:** Record is for the open one. At the top "Record both" (two) or "Record all" starts the rest together.
- **Tester's camera:** a small picture on the big one, lower right; it can be moved to another corner and hidden. Not in the side panel.
- **Notes** can be written from the start of the session; before a recording the field says they are not saved with one. The Mac's tags (Confused, Bug, Quote, Delight, keys 1 to 4) are on the website too.
- **Tester's name** can be changed at any time, also while recording.
- **No Pause.** Recordings on the laptop have none; stop and record again.
- **Ending soon** (the booking's last 10 and 2 minutes) is said in both.
- **Ending a session** lists its recordings and their upload first; afterwards the ended page shows them.
- **Today:** "Book a laptop". All labs a person can see are on the one page. Cancel is for one booking; a request still waiting is cancelled whole. A booking running now has Cancel too.
- **Asking, scheduling, starting:** same title, fields, order, defaults and date picker; "What are you testing?" is optional. Every refusal of the server, `asleep` too, has the same words.
- **Add laptop:** the Mac app's: the command with Copy, then "A set-up window then opens on the laptop", then the code.
- **Calendar and People** offer Change, Give, Free up and Cancel in the same cases: whatever the server allows.
- **Control** always opens full screen; no setting for it. The bar: the recording clock and Add section (while recording), Hold to talk, Listen, Draw, Point, Laptop, Exit full screen, End control. One line; pictures only when it does not fit. The tester's camera and the ending-soon notice show there too.
- **The row stays one row.** When it does not fit, the buttons keep their picture only, with their name on hover and for a screen reader.
- **Words** for lost, asleep, not heard, permissions, battery and disk are in one table, `docs/specs/lab-words.md`, which both follow and both test against.

Second comparison, from the pictures of both (2027-01-02):
- **Start a session, Book a laptop:** a page on the website, a dialog in the app. Inside them everything is the same. Start a session: Laptops you can use now, Name, Website to test, Crew.
- **Start session and Ask** are never greyed for a missing field: a press says what is missing (lab-words.md).
- **Recordings** is rows, as LW12 draws them, with a picture when there is one, and above them All / Mine / Shared with me and "Search names and notes". **Today** shows the last three as cards, those still waiting or uploading among them from the moment they stop (LW12), with the words of their rows. Newest first, no groups: every row has its date. Every typed word must be in the name, the laptop, the sharer or the notes written during your own sessions; WorkDrive is not read for it.
- **Roles in Crew** have a small arrow where the person looking can change them, and are plain text where they cannot.
- **Live heatmap** starts with everything off.
- **Do Not Disturb** is the two buttons On and Off as long as the laptop cannot say which it is.
- **Number on Admin** is amber, as on Requests. The lab's name has an arrow only when there is another lab to go to.
- **Full screen** says the same hint in both; only the keys differ.
- **Calendar's title** has the year when the week is not in this one, or runs over New Year.

## Open differences (2027-01-02)
| What | Website | Mac app | Closed by |
|---|---|---|---|
| Where a session is recorded, its upload and clean-up | tester's laptop, by itself | host's Mac, upload by hand | CR46 |
| Crew, invites, chat, roles, next tester, others' sessions in Live now | yes | no | CR39 step 2 |
| Side panel, live heatmap | none | none (one map at a time) | CR47 |
| Private messages | none | none | CR49 |
| Recording player, notes, upload percentage | yes | older player | LW12 |
| Maps of a finished recording in any mix | no | no | CR47, LW12 |
| Live gaze, and gaze in recordings | not computed | computed on the host's Mac | to be decided: where it runs, and the model's licence |

## Only on the Mac, on purpose
- Newbie (Beta; left as it is, built further later; nothing waits for it) and This Mac. Laptops paired by code before labs existed.
