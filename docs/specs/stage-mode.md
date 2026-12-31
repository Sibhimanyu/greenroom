# Stage mode: record a talk with the speaker's own slides

Experiment branch `sibhimanyu/studio-experiment` (off the studio-recording test copy).
IDs are S-numbers so they never collide with the studio spec's R-numbers.

## What it is

- **S1** Home's mode switcher gains a fourth choice, **Stage**, after Record. Stage works
  exactly like Record (cameras, Record pieces, arranger, countdown, takes, Edit) plus one
  more source: **Presentation**.
  - S1.1 In code the mode is `MeetingMode.stage`; `SessionMode` stays `.record` (Stage is a
    Record session with the presentation source available). Every `MeetingMode.record` check
    that means "a Record-style session" also matches `.stage`.
  - S1.2 The picked mode is saved like the others; the menu bar's mode list shows it.
- **S2** The Presentation source fills the recording's **screen** slot (like the whiteboard
  does), so every Record layout that holds a screen holds the slides. When the
  presentation is the source, the Mac screen is not captured.
  - S2.1 (owner, 2026-12-15) Stage has **no screen choices**: no Whole screen, A window or
    Whiteboard, and no Mac screen in the console. Entering Stage (or opening the app in it)
    makes the presentation the share. Home's dock swaps the Screen button for two: **Presenter**
    (its pop-out is the presenter code, the link state and the same-Wi-Fi fallback;
    value Waiting / Slide 3/12 / Live / Left) and **Questions** (its pop-out is the questions
    list, the session code and the join card switch; value "2 new", "5 asked" or "None yet").
    The Screen pop-out never offers Presentation.
  - S2.4 (owner, 2026-12-15) Switching away from Stage puts the screen choice back for that tab at once, but the
    presenter's connection, the room, the questions and the local presenter page stay up for 2 minutes; coming back
    within that reuses them (no new room, no new link, the presenter stays connected). After 2 minutes away, or on quit,
    they are shut down as S8 says. (Rapid tab clicks re-made the room each time: lost knocks and a layout-loop crash.)
  - S2.6 (owner, 2026-12-16) **Stage is its own session mode; one layout value.** `SessionMode` has `.stage`, derived from Home's tab in `syncSessionMode` only; the Stage-only facts (session up, console surface, end asks) read it, with no parallel `isStage` flags. Where Stage behaves like Record the rules ask `takesTheRecordPath`; the words and the console ask `== .stage`. The Layout tile on Stage opens the layout cards over the same value the console's layout row picks (`chooseRecordLayout`), in Stage's words (Layout, how you and the presenter's screen sit on the stage), with no Reset, no Saved in and no recording settings link. The screen slot is never an empty hole: before any presenter shares it holds a "Waiting for a presenter" card, so Home's preview, the console and the program draw the same picture for the chosen layout (`PresentationRules.slotShowsNoPresenterCard`). Tests: `StageSessionModeTests`.
  - S2.3 (owner, 2026-12-15) One code per Mac for the presenter and the audience; presenters knock and the Mac
    allows them: docs/specs/stage-webrtc.md S12.
  - S2.2 (owner, 2026-12-15) Stage has **no workspaces**: no Workspace button in the dock, and
    Start in Stage arranges no windows (the session holds no workspace).
- **S3** The presenter page. The Mac serves a page on the local network (the Wi-Fi camera's
  server, HTTPS port). Stage mode shows its address as a QR code, the link and a Copy button.
  The person presenting opens it on their own laptop or tablet and either:
  - S3.1 **Uploads a PDF.** The file goes to the Mac. The Mac draws each page itself (sharp,
    no streaming), and the page turns into a full-screen slide viewer on the presenter's
    side: arrow keys, space, click/tap and swipe go to the next or previous slide, and the
    Mac shows the same slide. Works on any browser, phone and tablet included.
    Keynote / PowerPoint: the page says "Export as PDF first" (conversion is later work).
  - S3.2 **Pastes a link** (Google Slides, Canva, Pitch, any web page). The page opens it
    full screen in the browser and streams that tab to the Mac as video (screen capture of
    the current tab, H.264 over the existing WebSocket, the Wi-Fi camera's encoder).
    Needs a desktop browser (Chrome/Edge best: it can offer "this tab"); the page says so on
    phones. Google Slides links are rewritten to their embed player (S7.1).
- **S4** The presenter is a separate connection from the phone camera: a phone camera and a
  presenter can be live at the same time.
- **S5** Status on the Mac: the Presentation source row reads Waiting for the presenter /
  Slides 3 of 12 / Streaming a link / Stopped / Disconnected (the screen slot then shows a card, never a frozen last frame and never black: S13.5).
- **S6** Same network only; nothing leaves the local network. The page carries the same
  one-time token idea as the phone pairing so a stranger on the Wi-Fi cannot take the screen.

- **S7** The presenter page is the projector surface, and Greenroom owns it. The presenter
  never has to leave it or switch tabs.
  - S7.1 (owner, 2026-12-15) A pasted link **plays live inside our page**: Google Slides through
    its embed player, Zoho Show through its Publish → Embed link (any region), PowerPoint Online as shared. Builds, transitions and YouTube videos in the
    deck play; the presenter drives it with clicks and arrow keys; the tab is streamed to the
    Mac (S3.2). Links are not turned into PDFs. PDF upload stays for simple decks and phones.
    A site that refuses to be framed gets a plain message suggesting a PDF; the page never
    opens another tab. The presenter's sound is not carried this round.
  - S7.3 HTML decks (reveal.js, Slidev, hand-made animated pages): a hosted one is a link
    (S7.1). One on the presenter's laptop is uploaded as a single .html file or a .zip of its
    folder; the Mac unpacks it, serves it on its own port (S8.3), and the page plays it
    live and streams it exactly like a link.
  - S7.2 The page always has a top layer above the slides that the Mac can fill or clear
    (a card with a title and body, or a question or join card, S9).

- **S9** Audience questions (owner, 2026-12-15).
  - S9.1 Hosted on the Catalyst project "greenroom" as an AppSail app (audience page at its root,
    API under /api, live updates over SSE), so the audience joins from any network.
  - S9.2 Each Stage session gets a 6-character code. The audience scans a QR code or goes to
    the audience page and types the code. They ask a question (optional name) and upvote others.
  - S9.3 The presenter's screen can show a join card: the QR code, the short address and
    the code. Greenroom shows or hides it.
  - S9.4 Questions arrive in a Questions panel in Greenroom (newest and most-voted). Nothing
    reaches the presenter's screen until the host picks "Show"; then it appears as the
    overlay card (S7.2). Hide, Answered and Remove are one click each.
  - S9.6 (owner, 2026-12-15) The recording shows exactly what the room sees: a shown question
    or join card is in the recorded picture too. For streamed decks it is already in the
    stream; for slides the Mac draws, the Mac draws the same card on the slide.
  - S9.8 (owner, 2026-12-15) Card look: light, warm, Greenroom (DESIGN.md), not a plain black box. Question card: TOP centre (owner, 2026-12-17: the back rows could not see it at the bottom; see S9.17), 64% of W wide, 3% of H down from the top, white, radius 1.4% of W, soft shadow, a 0.5% lime (#78C000) bar down the left edge, a top row of the Greenroom mark and a lime "QUESTION" pill, the question in ink (#101828, semibold, 2.4% of W, 6 lines at most), the name in #475467 after a dash. Join card: centred both ways and big, 32% of W wide (34% would pass 80% of the height at 16:9), white, radius 1.6% of W, the mark and "Ask a question", the QR spanning the card, the address `greenroom.onslate.in/ask`, the code in big monospaced ink letters; behind it the whole slot is faded by a black 55% scrim. A question and the join card together: the question stays at the top, 3% to 67% of W, with the join card as a side panel at the bottom right (it no longer shares the question's row). Lime is a fill only, never text. Both places draw it from `StageCardLayout` fractions: `present.css` (vw/vh) and `StageCardDrawing`. An address too long for the card is set smaller until it fits, on the Mac and on both presenter pages; it never runs off the edges (2026-12-24).
  - S9.9 (owner, 2026-12-15) A card (question, join) appears exactly once in the recording, once on the Projector and, when the presenter's laptop drives the room, once on that laptop: never doubled, never silently missing. One pure decision, `CardOwnerRules.decide(projectorOpen, picture, ...)`, gives `macDraws` (cards composited on the screen-slot picture: the recording and the Projector), `pageDraws` (overlays sent to the presenter page) and a console note. The page says how it shares on `control` (`share`, stage-webrtc.md): `greenroomTab` (its own "Share this tab": the deck is in our page, so what the page draws is captured), `otherTab` (a private deck in its own tab), `screen`, `pdf`, `none`; until it says (older cached page, new hello) the kind is `unknown`.
  - S9.10 (owner, 2026-12-15) The cards the Mac draws come in and go out with a short motion, on the Projector and in the recording alike (one drawing function, `StageCardDrawing.compose`, every frame; Reduce Motion gives a plain fade). Enter: 350 ms, ease-out, fading in while sliding DOWN from above (since 2026-12-17 the card comes from the top) with a slight settle. Exit: 250 ms, ease-in, fading out while sliding UP. The question card's hop is mirrored (starts 24 px high, overshoots 6 px low); the join card still rises from below. One question replaced by the next: a 300 ms cross-fade of both, never an exit then an enter with a gap. A hide during an enter (or a show during an exit) turns round from where the card is, with no jump. A card the room already has when the Mac starts drawing (Projector opened) just appears. The motion is the pure `CardTrack` (`CardMotionRules.swift`, `CardMotionRulesTests`) read at the frame clock; the S9.9 once-only decision is untouched.
  - S9.10a (owner, 2026-12-16: "those are master") The question and join cards are on top of whatever the screen slot holds: the host's own slide, the presenter's picture, a PDF page, black (after a stop, a lost presenter or a vanished display: stage-webrtc S29.9, no "stopped" picture in the recording), or nothing yet (a plain backdrop). One function composes them (`PresentationFeed.pictureWithCardsLocked`) for the recording and the Projector, and the Projector shows them even in a layout with no screen. With the presenter stopped and the Projector closed the room has no screen of ours, so the console says the room sees the card when the presenter shares again. A tall own slide sits on a 16:9 black canvas so its cards keep their size (`OwnSlideRules.canvas`).
  - S9.10b (owner, 2026-12-16) A question dims the picture behind it exactly like the join card (55% black), in the recording, on the Projector and on the presenter's page. It dims once with both up, and stays dark while one question crosses into the next (`StageCardLayout.scrim`, `Rules.dims`).
  - S9.17 (owner, 2026-12-17) The question card is at the TOP of the room picture, so people in the back rows can see it. It must not cover slide titles: while a question card shows, the slide picture eases down and scales into the space below the card (aspect kept, centred horizontally), and eases back to full size when the card goes. The card sits in a band at the top, sized from the card's real height: band = 3% margin + the card's height + 2% gap; the slide scale is 1 minus the band (never under 0.4). The slide follows a switch to a taller or shorter question (340 ms), comes in with the card (560 ms) and goes out with it (260 ms). Reduce Motion: the card fades only and the slide jumps, no movement. The text size is unchanged (2.4% of W, 6 lines at most), checked at 1920x1080 and 1280x720. The join card is centred as before when alone; with a question it is the side panel at the bottom right, clear of the card (x 71% to 97%, the question 3% to 67%). One place decides it on each side: `rules.js` `cardLayout` / `slideRoom` (the page moves `#roomVideo` and `#hsStage`, `overlay.js` `roomTo`) and `QuestionPlacementRules.swift` (`QuestionPlacement`, tested `QuestionPlacementRulesTests`; `StageCardDrawing.compose` places the slide over the backdrop for the Projector and the recording, and so the Stage console's program preview). Render: `scripts/render/card-motion.sh`, a sample slide with a title.
    | Screen slot holds | Projector | Mac draws | Page draws | Console note (a card shown) |
    |---|---|---|---|---|
    | nothing / status card | open | yes (S9.10a) | no | none |
    | nothing / status card | closed | yes (recording) | no | "The card is in the recording. The room sees it when the presenter shares again." |
    | PDF slide (Mac-drawn) | open | yes | no | none |
    | PDF slide | closed | yes | yes (the laptop shows the PDF on our page, not captured into the Mac's render: no double) | none |
    | own slide (the screen source) | open | yes | no | none |
    | own slide | closed | yes | no (the laptop is not showing it) | "Your slide and its cards are in the recording; the audience screen shows the presenter's laptop." |
    | presenter video, `greenroomTab` | open | yes | no | none |
    | presenter video, `greenroomTab` | closed | no | yes (captured into their video once) | none |
    | presenter video, `otherTab` / `screen` / `unknown` | open | yes | no | none |
    | presenter video, `otherTab` / `screen` / `unknown` | closed | yes | no (a whole screen could capture our page: the page never draws) | "Questions go into the recording, but the room won't see them: the presenter is sharing another tab / their whole screen / the presenter's page didn't say how it shares." |
    | presenter video, `roomScreen` | any | yes (recording) | yes (the page plays the capture on the room display; its cards are on the other display, so not captured) | none; the console Presenter card says "Audience screen: on the presenter's laptop" |

    Invariant (tested over every combination): for presenter video never both the Mac and a captured page card; exactly one of them. Also a card shown while the current shot does not show the screen slot: "On camera now: the card isn't in the recording." Every input change (Projector, share kind, the picture's kind incl. own slide on/off and status cards, cards set or cleared) ends in `PresentationFeed.recompute`, which sends or clears page overlays only when `pageDraws` changed and bumps the sequence so the recorder redraws. Handover without doubles: page to Mac (presenter video) clears the page first and the Mac starts `CardOwnerRules.handoverDelay` (0.5 s) later, because the page's card is still in video in flight; Mac to page, the Mac stops as the page is told. A brief gap is acceptable, a double is not.
  - S9.9 (owner, 2026-12-15) Every code a person types is digits only, no letters anywhere: six digits kept as a string (leading zeros count), shown grouped "483 920", accepted with or without spaces or dashes. The one session code is the audience code, the presenter code and the co-host code. The server makes it from random bytes, never reuses a code that exists, and limits wrong guesses per IP (15 a minute, 100 an hour: 429 before any lookup), since six digits are only a million. An old letters code is simply not found: the Mac that stored it makes a fresh numeric room. Pages use `inputmode="numeric"`, `pattern="[0-9 ]*"`, `autocomplete="one-time-code"`.
  - S9.10 (owner, 2026-12-15) The host and co-hosts can add questions. Stage console, Questions card: an "Add a question" field (one line, Return adds; empty or whitespace is ignored; the audience's 280-character limit). It goes through the same service endpoint as an audience question (no name, so no card shows one), so it sits in the same list and is shown, answered or removed like any other; the lists show its author ("Host", or the co-host's name), which only this Mac knows (`AudienceQuestion.author`, `QuestionsService.addQuestion`). The co-host page has the same field (action `addQuestion {text}`, validated by `cohost-rules.js`, run on the Mac; the co-host's name is the author). Pure rules: `QuestionsRules.cleanQuestion`/`author`/`listName`/`addOutcome`. The service's per-device rate limit (5 a minute) covers host and co-hosts together. Needs the questions server and the Slate site published for the co-host page.
  - S10.21 (owner, 2026-12-15) The Co-hosts card has no paragraph explaining how a helper joins: only the knocks and who is in (the code is in the one banner, S10.23).
  - S10.22 (owner, 2026-12-15) A knock (someone asks to present, or to co-host) is hard to miss: the full sentence on as many lines as it needs, Allow and Decline under it, the row slides and fades in (250ms ease-out) and its amber (`Brand.net`) edge breathes about every 2 s until a button is pressed. Reduce Motion: a steady edge, no movement. Both kinds use the one `KnockRow`.
  - S10.23 (owner, 2026-12-15) The session code is written once, large, at the top of the sidebar ("Code", then "202 222" in 30pt monospaced tabular figures, then `greenroom.catalystappsail.in`); the small copies in the Presenter header and the Co-hosts card are gone.
  - S10.24 (owner, 2026-12-15) The presenter page offers two ways for now: "Present a link" (only Zoho Show and Google Slides, `Rules.checkLink`, else "Paste a Zoho Show or Google Slides link.") and "Present on the audience screen" ("Your laptop shows on the audience screen, with audience questions on top."). "Upload slides" and "Share your screen" stay in the code behind `Rules.OPTIONS`. Safari users see "Click the screen you want to share." (its picker has no Share button; the room screen option uses it). A cancelled picker or the person's own Stop sharing shows no error; only a system refusal (NotAllowedError "by system", SecurityError) says to allow Screen Recording in System Settings (`Rules.shareFailureText`).
  - S10.25 (owner, 2026-12-16) **Notes only while a recording is happening**, in Stage, Record and a meeting. ONE pure rule, `NotesRules.block(RecordingPhase)` (`App/Recording/NotesRules.swift`, `NotesRulesTests`): a note or marker needs a take that is open (rolling or paused); otherwise the reason is "Start recording to add notes." Every surface and the action read it: the console's Notes card folds to its title plus that one quiet line (no text box, no Add marker); the meeting bar's and toolbar's Notes cells and Record's bar button stay but fade with `.unavailable(because:)` while notes are closed (`NotesRules.openBlock`: closing is always allowed); the notes bar and the Meeting side/popped panel keep their field but disabled with the reason as its placeholder and no clock; the shortcut and the menu bar item say the reason in a toast (`SessionNotes.guardedToggle`); `SessionNotes.commit/markMoment/addNote` refuse, so a co-host's note or marker answers with the reason. The co-host page folds its Notes card the same way (`Rules.notesBlock`). Never a "0:00" note with no take. **Unsent words are never lost:** when the take closes under typed text (`NotesRules.keepsUnsent`), `SessionNotes.update()` saves it as a note of that take, stamped where typing began (the first keystroke's take time), then the card folds. Notes already in `notes.jsonl` (including old ones timed `timedFrom: "session"`) load and stay editable on the session page as before; the file format did not change.
  - S10.26 (owner, 2026-12-16) **Fields and the Questions card.** The notes box and "Add a question" share ONE look (`ConsoleFieldStyle`, `.consoleFieldBox`, `ConsoleTextArea`/`ConsoleLineField` in `App/UI/ConsoleField.swift`): fill, radius, border, green focus ring, padding and 13pt text. The notes box is an NSTextView with no inset of its own that draws its placeholder where the caret will be (`PlaceholderTextView`), so caret and placeholder start at the same point at any text size (it was a `TextEditor` with a hand-padded placeholder). The Top / New switch and vote counts exist only while "Everyone sees all questions" is on (`QuestionsRules.listView`; the co-host page: `Rules.questionView`): off, the list is newest first with no votes; on, the switch returns with the last choice. The header keeps one height so nothing jumps.
  - S10.27 (owner, 2026-12-16) **The Presenter card.** Title row: status dot, state, a quiet Remove (and Stop for slides). While a picture streams, three labelled facts in a fixed grid: Picture ("640 \u00d7 412", with "\u00b7 Sharp" on its label while a sharp still shows), Speed ("19 fps"), Connection (Steady / Adapting / Weak: `PresenterCardRules.connection`; tooltips hold the data rate and path). One amber line with an icon, wrapped, saying what to do. One quiet line, "Showing on the presenter’s laptop". Other states have no facts row. Nothing truncates at 280 pt. The co-host page shows the same facts on one line. The sidebar's top gap is one source, `StageConsoleRules.sidebarTopInset` (the window's own title-bar inset is not added to a fixed 52).
  - S10.28 (owner, 2026-12-16) **A small whole screen is not a small window.** The presenter page says "Your shared window is small" only for a window or tab; for a whole screen (`displaySurface` "monitor") that arrives well under the screen's size (under 75% of the screen in device pixels, fitted in 1920\u00d71080) it asks the browser for full size again (`Rules.regrab`, at most twice, 2 s apart, then quietly stops; the encoder reconfigures by itself when frames grow) and, if it stays small, says "The picture is arriving small. Press Stop and share again." (the Mac's card: "...Ask the presenter to share again."). The hidden frame-source <video> is full size, not 2 px (Safari may size a capture to the element that shows it). Needs the Slate site published.
  - S9.11 (owner, 2026-12-15) Private by default. The setting "Everyone sees all questions" is OFF by default and lives on the questions service's session (one value: `everyone_sees`), so the console, the co-host page and every audience page agree and change live. OFF: an audience page lists only its own questions (the page sends its device id: `GET /session/:code/public?deviceId=`), with no votes and no vote button, and the vote endpoint answers 403. ON: today's behaviour. The host's console and co-hosts always see every question. The toggle is in the console's Questions card and on the co-host page (action `setEveryoneSees {on}`; the Mac posts `POST /session/:code/settings`). Pure rules: `QuestionsRules.cleanReply`/`decodeListing`, `publicView` and `cleanReply` in `server/questions/appsail/rules.js`.
  - S9.12 (owner, 2026-12-15) Un-vote: tapping a question you voted for takes the vote back (`POST /question/:id/unvote {deviceId}`; the server keeps one vote per person per question, recounts and tells everyone).
  - S9.13 (owner, 2026-12-15) Private reply: the host (console, a Reply button on each question) or a co-host (page, action `replyQuestion {questionId, text}`) replies to a question (`POST /question/:id/reply`, up to 500 characters, empty takes it back). Only the person who asked sees it, under their question on their own page, whatever the toggle says; it never reaches the room screen, a question card or another audience member (the public list adds `reply` only to the asker's own row). The console and co-host lists show "Replied: ..." so the team knows. Needs two new Data Store columns: `QSession.everyone_sees` (boolean) and `Question.reply` (text).
  - S9.14 (owner, 2026-12-15) Two codes per Stage session, always different random six-digit codes. The AUDIENCE code is for asking questions only (the room screen's join card, the audience page). The TEAM code is for presenters and co-hosts only: it is never drawn on the room screen, the join card, the recording or the audience page, and the console shows it (labelled "Team", with a Show QR button; the QR opens `greenroom.onslate.in/?team=CODE`, where the person picks Present or Co-host and then knocks; the host still presses Allow). The server routes by code: stage and co-host rooms are keyed by the team code (`getSessionByTeamCode`), so the audience code opens none, and the team code is not a questions session. `GET /api/questions/code/:code` says what a code is for (`audience` or `presenter`; the old word `team` is still read by clients for one release); the home page's code box uses it (audience: Ask; presenter: straight to `/present/#CODE`, no choice screen). *(2026-12-20, plan `crew-signin-only`: the TEAM code is the PRESENTER code. It no longer opens the crew room at all: the crew joins by sign-in and invite, stage-cohost C2.1. The console labels it "Presenter code"; its QR opens `/present/` directly.)* The console shows both: "Audience 202 222" and "Team 481 903". (2026-12-18: the Audience code, its "Audience QR" button and the "Join card" switch live at the top of the right-hand Questions panel, one row that wraps when narrow; the left codes card holds only Team with Presenter QR and Co-host QR, and the service address. The "On the screen" card no longer has the Join card row. The Projector button is now the Room screen bar item, see stage-hop H12.) "New code" replaces the TEAM code only, on the same session (`POST /session/:code/team-code`): the old code stops taking new knocks and stops being a way in, but the presenter and the co-hosts already let in stay (the rooms are keyed by the session; the old code stays an alias that only serves people with a token, and is gone with the session). The audience code does not change. A session made before team codes existed keeps working with its one code, and while the Data Store columns (`QSession.team_code`, `QSession.everyone_sees`, `Question.reply`) are not there yet the service falls back to one code for both jobs and "everyone sees" (so publishing before the columns exist breaks nothing).
  - S9.15 (owner, 2026-12-15) Fresh codes every session. The pair belongs to ONE Stage session: made the first time Home's presenter panel or the console needs one, kept when Start Session follows (the presenter stays connected), dropped at End session, when Stage mode is left and at quit, and never reused; the service forgets both at once (`POST /session/:code/close {end: true}`); a session whose Mac vanished (crash, closed lid) expires by itself 12 hours after the Mac was last heard from (its list reads push the time forward, at most every 30 minutes). Home's presenter panel and the console share the one pair: made on first need, the same after Start Session, dropped when Stage mode is left (after the keep-alive) or the app quits (best-effort close within 1.5 s). Nothing is kept in the Keychain any more. After End session a fresh pair is made for the next need. One owner: `SessionCodeLedger` (pure, tested `SessionCodeLedgerTests`) driven by `QuestionsService`.
    - S9.15a A code that belongs to a session that has ended or expired is not a wrong code (a venue behind one address is never locked out when a session ends): it answers 404 `{ended: true}` (the Ask page says "This session has ended."), on the questions, stage and co-host routes alike. Only codes that never belonged to a session count towards the wrong-code limit, and a request with the right host key is never refused by it. A 429 on the Ask page says "Too many tries. Wait a minute."
    - S9.15b Rooms follow the stored session: any call with the host key, and an open host connection, push the stage and co-host room's expiry forward (12 hours from the last sign of the host), so a long session is not dropped mid-way.
    - S9.15c A new session is created closed (the audience waits; Start Session calls `/open`). The app asks for two codes with `teamCode: true` in `POST /session`; without it (an older app) the session has one code for everything, everyone sees, is open at once and lives 90 days.
    - S9.15d The Data Store insert falls back to the no-new-columns shape only when the store reports an unknown column; any other failure is an error (a session is never silently made public).
  - S9.16 (owner, 2026-12-15) A question row shows the asker and votes on their own line, then ONE main button (Show or Hide), Reply and a "\u2026" menu holding Answered and Remove (`QuestionsRules.rowActions`); nothing truncates at the console's narrowest width. The co-host page's buttons wrap.
  - S9.7 Built (Mac side, 2026-12-15): `App/Questions/` (rules, service, panel). A session is created when Stage is entered and closed when it is left ("Start fresh" empties the list under the same code; since stage-webrtc.md S12 the code is the Mac's room, kept across visits). The list is live over SSE with 4 s polling as the fallback. The join card shows the short address `greenroom.onslate.in` and the code in big letters; its QR carries the direct link to the questions app. Question and join cards travel to the presenter page as overlay messages with a `kind`, and for Mac-drawn slides are drawn on the screen-slot picture by `StageCardDrawing` with the same proportions as `present.css`.
  - S9.5 Code server/questions/; host actions need the session's host key; rate limits per
    device; sessions expire after 24 hours.
- **S8** Safety (review round, 2026-12-15).
  - S8.1 The presenter server listens whenever the meeting mode is Stage, with or without a paired phone, and does not stop mid-talk when the last phone is unpaired.
  - S8.2 A zip is listed before it is unpacked and refused for any symlink, absolute or `..` name, more than 5000 entries or more than 1 GB; what lands on disk is checked again.
  - S8.3 Uploaded decks and mirrored sites are served on a separate HTTPS port (their own origin, paths at the root), reached through `/__enter` which sets an HttpOnly, Secure, SameSite=None cookie carrying a per-deck key. They cannot reach the presenter page, its token, its socket or its upload; the deck key only allows GETs there. The frame is sandboxed (scripts, same-origin, forms, popups, presentation).
  - S8.4 The Mac only fetches public websites: IP literals, `localhost`, `*.local`, and names that resolve to loopback, private, shared (100.64/10), link-local, multicast or IPv6 ULA/link-local addresses are refused; a redirect to another host is not followed; only http and https. Google Slides, Zoho Show and PowerPoint embeds are never mirrored. The Mac may *check* them (S8.12: one GET, no cookies, redirects only inside the player's own hosts, the first 400 KB read and dropped, nothing kept).
  - S8.12 (owner, 2026-12-15) A private Google deck needs the presenter's Google sign-in cookie, which browsers block inside a frame on another site, so the frame would show Google's own error that our page cannot see. A known player's link therefore gets a look from the Mac (`POST /present/link` answers `direct` or `blocked` with a `reason`: `google-private`, `zoho-private`, `powerpoint-private`, and always the `src`). The frame loads either way (sandbox adds `allow-storage-access-by-user-activation` and `allow-popups-to-escape-sandbox`, and `allow="storage-access"`, for known players only). On `blocked` a helper strip sits above it until "Start presenting": per-browser steps to allow cookies, "make it public" / "Publish to the web", "upload a PDF" (animations and videos are lost), and "Try again" (re-looks and reloads). Publish-to-the-web links (`/d/e/2PACX.../pub|embed`) are public and become `.../embed?start=false&loop=false&delayms=60000`. A failed look is `direct`.
  - S8.5 The mirror streams bodies (at most 300 MB per response) through one shared URLSession, drops X-Frame-Options and CSP, forwards no cookies.
  - S8.6 The presenter token is new whenever Stage mode is entered and when "New link" is pressed in the Presentation panel, which also drops a live presenter. Leaving Stage closes the presenter's socket and deletes the PDF, deck folder, mirror and temp files.
  - S8.7 A connection that is not a socket is cut when idle (10 s), not while a reply is pending; link check, mirror and unpacking have their own longer limits.
  - S8.8 Slide pictures are made at a few widths (960, 1280, 1920, 2560, 3840), about 12 are kept (least recently used out), and drawing or encoding one never holds up changing the slide.
  - S8.9 The link and HTML-deck path is two clicks: "Share this tab" (the browser's share question comes straight from that click), then "Start presenting" (full screen, focus on the frame, only then is anything sent). If the browser leaves full screen when sharing starts, "Start presenting" is shown again.
  - S8.10 One upload at a time (409 when busy) and none when the disk has under 2 GB free.
  - S8.11 `.presentation` is kept in memory only. The saved share target holds what was shared before, so an older build sharing the same settings keeps the saved window or app.

- **S10** The Stage console (owner, 2026-12-15; rebuilt as a page 2026-12-15, layout A of `canvases/stage-console-layouts.canvas`).
  During a Stage session the main window itself becomes the console: a PAGE like Sessions, in Greenroom's own look
  (DESIGN.md tokens, light and dark with the rest of the app, no custom dark panel, no glass on content). When Start Session
  has settled it fills the screen the way the Sessions page does (the window's page frame, `WindowFrameRules.filledPageFrame`),
  and End session returns Home at the window's old size. Four parts:
  - S10.1 Window toolbar (the system's, not a custom bar): the session name with "Stage session - questions open / not open
    yet" as the subtitle; on the right REC dot and time, Pause/Resume, Stop recording (two-step), Notes (puts the cursor in the
    notes box), End session (two-step, red). While nothing records: a red **Record** button instead of time, Pause and Stop. A
    Back button returns to Home.
  - S10.2 Centre: the program, the live picture being recorded (the real program, not a copy), at the recording's exact 16:9
    (`StageConsoleRules.programFrame`; it scales with the window, never stretches, spare room is plain background), with the
    Record layout presets under it, one click each.
  - S10.3 Left, the window's system sidebar (~300 pt, `NavigationSplitView` sidebar column, always shown on this page):
    **Presenter** (connected state, "Slide 4 of 12", Stop for a deck, previous/next for a PDF deck, a knock as a row with
    Allow (prominent) and Decline, the code in the header); **Cameras** (each camera with an On/Off switch; "+ Add camera" opens
    the same phone-pairing sheet as Home's camera pop-out); **Sound** (the microphone with its live meter and "Change mic";
    the Mac's sound, with a switch, where the take records it); **On the screen** (the join card switch; the question showing
    with Clear). No Mac screen (S2.1).
  - S10.4 Right column (~340 pt): **Questions** (Top/New, rows with votes and Show / Answered / Hide; "Questions open when the
    session starts." before the session, S14.7) above **Notes**: a real multi-line box, always visible, that saves into the
    session's notes (`SessionNotes`, `notes.jsonl`) at the moment the first key was pressed (Save note, Command-Return), and
    "Add marker" (was "Mark this moment") which saves a time-only note.
  - S10.5 Surfaces: a Stage session shows nothing floating while the console page is up. With a take rolling and another
    page up (Back to Home), the pill stands in with a Console button; with no take, Home shows its live row (End session,
    Open console). Open console and the pill's Console button switch the main window to the page. Record mode keeps its pill.
  - S10.6 The page is never in the recording: Stage records the presenter's slides and the cameras (the Presentation feed is the
    screen slot), not the Mac's screen, and Greenroom's own capture leaves the whole app out by filter besides.
  - S10.7 Built (2026-12-15), `App/UI/StageConsole/`: `StageConsoleRules` (which surface, the page's sizes and 16:9 frame, the
    subtitle and the words), `StageConsoleView` (`StageConsoleSidebar`, `StageConsoleContent`, `StageConsoleBar`, drawn from
    plain values, so `scripts/render/stage-console.sh` draws the real views with sample data), `StageConsoleLive`
    (`StageConsoleFeed` reads the coordinator, `PresentationFeed`, `QuestionsService`, `SessionNotes`; the sidebar, toolbar and page
    views). `MainPage.stageConsole` in `ContentView`: the sidebar column, toolbar items and page layer swap in with the same
    page-change motion as Sessions. `CoordinatorController.openStageConsole()` runs when the start has settled
    (`RecordSessionHost.startSettled`); `sessionEnded()` sends the window Home. The old dark panel (`StageConsoleWindow`) and its
    remembered frame are gone. The program picture is its own feed (`coordinator.consolePreview`, 1280 px, 20 fps, program viewer
    `.console`, requested while the page shows). Reused: `RecordLayoutRules.cards`, `coordinator.tapRecordCamera`,
    `PhonePairingSheet`, `QuestionRow`, `LevelMeterView`, `SharePopoutRules.applying`. Not built: a live thumbnail per camera, and
    a meter for the meeting's other voices (Stage has none).
  - S10.8 A **Projector** button in the console's bar (before Notes; moved to the bottom bar by S10.9) pops the Projector out full screen onto the first extended
    display, for the audience: it shows what is on air (slides, join card, a question, whatever scene) without the owner's camera
    (R54). Off unless pressed; lit while open; pressing again closes it. With no second display, or a mirrored one, the button is
    disabled and its help says why (`RoomDisplayNote` words). The display going away closes it. Rules: `StageConsoleRules.projectorButton`;
    action: `CoordinatorController.toggleProjector()` (`CoordinatorController+Projector.swift`), which reuses `RoomScreen.toggleOnSecondDisplay`.
  - S10.9 (owner, 2026-12-15) The session's controls are a **labelled bar along the bottom of the console page**, not icon-only toolbar
    items (nobody could tell the dot from the Projector glyph). Left to right: the Record group, Projector, a spacer, then
    End session alone at the right end (red). Record group: idle = red dot + "Record"; rolling = red dot + the time (mm:ss, h:mm:ss
    from an hour) + "Pause" + "Stop"; paused = "Resume" + "Stop" with the time read as "Paused 04:07". The Projector button names its
    state: "Audience screen: off", "Audience screen: on · <display name>" (`NSScreen.localizedName`; Brand green while on), disabled as
    "Audience screen: no second screen" / "Audience screen: screen is mirrored"; help text as in S10.8. At a narrow width the display's name drops
    (`ViewThatFits`). The Stop and End questions (`EndAsk`) take the bar's place in the same row. The top toolbar keeps only the Back
    button, the session name and subtitle and whatever else the window has (the share eye). Words and state: `StageConsoleRules`
    (`recordGroup`, `elapsedClock`, `projectorButton`); view `StageConsoleBar` (docked, plain, not glass).
  - S10.17 (owner, 2026-12-15) **Remove the presenter.** While a presenter is connected, in any phase (`StageConsoleRules.presenterConnected`:
    slides, streaming, stopped, or a connected link even before it shares), the PRESENTER card shows **Remove**; one press asks
    "Remove the presenter?" with Remove / Cancel. Not Stop (that only stops the slides). The Mac closes the peer, calls
    `POST /api/stage/<code>/kick` (X-Host-Key), and the screen slot shows the calm "Presenter disconnected" card. The presenter page
    says "The host removed you from presenting."; its token is dead, so a reload knocks again and needs the host's Allow.
    Co-hosts get the same button (`removePresenter`, stage-cohost C4/C7).
  - S10.18 (owner, 2026-12-15) **Cameras list is the Record list.** The console's CAMERAS and Home's Record Camera pop-out draw ONE list
    (`RecordCameraRules.sources`): the Mac's cameras, then every paired phone/browser that is **connected right now** (socket live,
    sending or ready) as "<name> · Wi-Fi" with its state (Connected / In the picture) and the same switch. A phone that is
    away has no row (no "Waiting for the phone"; pairing and managing stays in "+ Add camera"), on Home's pop-out too. If it was
    switched on, the choice is remembered, nothing shows meanwhile (the picture just lacks it), and it is on again when the phone
    reconnects. The list redraws when a phone connects or drops or a camera is plugged in or out.
  - S10.19 (owner, 2026-12-15) **One see-through surface; no Notes button; Add marker.** Every panel of the console draws the SAME
    surface (`ConsoleSurfaceStyle` / `.consoleSurface`: a 6% tint of the primary colour and a hairline, no material, no solid fill),
    so the Questions card, the Notes card, the sidebar's cards and the notes box sit on the window's backdrop as the sidebar does; the
    bottom bar has no fill, only the hairline on top; the program preview stays opaque. The bar's Notes button is gone (the box is
    on the page; `focusNotes` is removed from the actions and the co-host list). "Mark this moment" is renamed **Add marker**: it
    saves a time-only note ("Marked moment") at the take's current time, which the editor lists on the timeline for jumping or
    cutting a clip. Help: "Drops a marker at this moment in the recording, so you can find it later in the editor."; disabled
    while not recording with help "Starts working once you record." Same name on the co-host page.
  - S10.29 (owner, 2026-12-17) **Add marker is replaced by Clip.** The Notes card's "Add marker" (S10.4, S10.19), `StageConsoleActions.markMoment`, `StageConsoleRules.markMomentTitle/markMomentHelp`, `SessionNotes.markMoment` and the "Marked moment" note are removed; the card's header now says "Clip last 1 · 2 · 5 min" (`StageConsoleActions.clip`, one click each, never confirms: clipping changes nothing in the room). Same as the clip shortcuts (`CoordinatorController.clip(minutes:)`, `ClipRules`); faded with the reason when no session / no buffer. Co-host: docs/specs/stage-cohost.md C4.1.
  - S10.20 (owner, 2026-12-15) **The sound meters move before Record.** The SOUND meters read one source
    (`CoordinatorController.liveMicLevelDB()`, `LiveLevelRules`): a read holds the recorder's microphone open (a 2 s lease), so a
    sound check works with no take and with a take paused. A connected Wi-Fi phone adds a row "<phone> mic" with the note
    "Recorded on its own track" (studio-recording R122.7).

### S9 Audience reactions and the session's name (owner, 2026-12-18)

The people on the ask page can say how it is going, separately from notes (notes are the crew's own; reactions are what the audience
thinks of what is on screen). Built in `server/questions/appsail/reactions.js` and `server/short-link/site/ask/`; the Mac and the crew
page contracts are in `docs/specs/crew-catalyst-sync.md` K9 and K10. Not deployed yet.

- Ask page: a card "How is it going?" above the question box: five round buttons (72 px, 56 px minimum) and a sixth `+`. A tap sends at
  once (no account; the same device id the page uses for votes), floats the emoji up (transform and opacity only), dims that button for
  about a second (a draining lime tint), and says "Sent". With reduced motion there is no float; the dim and the "Sent" line remain.
  `+` opens a sheet (bottom sheet on a phone, centred card on a desktop) with 40 common emoji and a field "Or type any emoji", which
  accepts exactly one emoji (a flag, skin tone, joined family or keycap counts as one; text is refused, here and on the server).
  The page works in light and dark (tokens only).
- The row is hidden while the session is closed, when reactions are off, and when the server does not send `reactions` (an older
  server). It hides at once when the switch goes off (the live change event), and quietly if a tap ever answers 409 "Reactions are off.".
- Server: `POST /api/questions/<code>/react {emoji, device}` (also `/session/<code>/react`). 200 `{ok, emoji}`; 400 bad device or
  not one emoji; 409 closed session or reactions off; 429 too fast. Limits: per device a burst of 5 then one a second, per IP 600 a
  minute (a venue is one address, so "new devices per hour" does not apply).
- Nothing is stored per tap. Taps are counted in memory into 10-second buckets per session `{t (bucket start, ms), take (seconds into the
  take from the co-host room's latest snapshot, else null), counts: {emoji: n}}`. A closed bucket (by its own timer) is written to the
  Data Store table `QReaction` (code, bucket_ms bigint, take_s bigint (-1 = none), counts text JSON) and kept in memory (2000 per
  session). A missing table keeps buckets in memory only, logged once.
- The session's five: `QSession.reaction_set` (text, JSON array of exactly 5 distinct single emoji; default
  `["❤️","👍","👏","😂","🤔"]`) and `QSession.reactions_on` (boolean, default on). A missing column keeps them in memory only
  (the answer then says `"stored":"memory"`). Operators, moderators and the host choose them (K9.2). Any other emoji is still sent with `+`.
- Ask pages learn changes live: the change event of the existing session stream carries `reactions {enabled, emoji}` and `title` once a
  session has them, and the page applies them before its version check. The polling answers (`GET /session/<code>`, `.../public`) carry
  the same, so a page without a stream catches up on its next poll.
- The session's name: operators and the host name the session (K10). The ask page's big title shows it live, and the Mac saves it as
  the session's name. 1 to 80 characters, written to `QSession.title`.
- Console: create columns `QSession.reaction_set` (Long Text) and `QSession.reactions_on` (Boolean), and table `QReaction`
  (`code` text, `bucket_ms` bigint, `take_s` bigint, `counts` text) by hand; until then everything works from memory.

## Not in this round
Slide audio/video sound from the link stream; Keynote/PPTX conversion; presenter notes or
a timer on the presenter's side; more than one presenter at a time.

## S13 Presenter page polish, private decks, real Stop (owner, 2026-12-15)

- S13.1 States on the presenter page, each with its own clear look and one line of words: Enter code → Asking the
  host (waiting, with a quiet animated indicator and Cancel) → Connecting to the Mac (indicator) → Connected (a
  steady green mark, "Connected to <Mac name or 'Greenroom'>") → Choose what to present → Presenting → Stopped.
  Every button that starts work shows it is working (disabled, inline spinner) until it succeeds or fails, and a
  failure says what to do next. No state is ever blank or stuck: each waiting state has a timeout with Try again.
- S13.2 The page must look designed, not generated: DESIGN.md type, colours, spacing and radii; the Greenroom mark;
  no gradient blobs, emoji, glow cards, or centred-everything hero layout. Laptop first (presenters use laptops),
  still usable on a tablet.
- S13.3 Private decks (sign-in needed): a framed page cannot use the presenter's Google/Microsoft/Zoho sign-in
  (third-party cookies are blocked and only the deck's own site could ask for storage access). So when the probe or
  the help strip says the deck is private, the page offers **Present it from its own tab**: Open the deck (a normal
  new tab, where they are already signed in, or sign in there), then **Share that tab** (screen capture of a browser
  tab), and it streams like a link (S3.2). The frame route stays for public decks.
- S13.4 **Stop** really stops: screen capture tracks end, full screen exits, the Mac is told `{"type":"stop"}` on the
  `control` channel first, then the page returns to Choose what to present with the deck remembered (PDF) so
  **Start** resumes from the same slide. Ending the share from the browser's own "Stop sharing" bar counts as Stop.
- S13.5 The Mac never keeps a frozen last frame on the screen slot after Stop, a lost presenter or a `bye`: it draws a
  plain card ("The presentation has stopped" or "The presenter disconnected", small line "It comes back when they
  start again"), DESIGN.md colours, so the recording and the projector show that instead. The console and the
  Presenter button say Stopped / Disconnected. A new slide or video frame brings the picture back (a `hello` alone does not, so no stale frame returns).

### Built: Mac side (S13)

- Feed states `PresentationFeed.Status.stopped` and `.disconnected` replace `presenterLeft`. `presenterStopped()` (a
  `{"type":"stop"}` on `control`, `StageControlMessage.stop`, handled in `PresenterPeer.controlText`) and
  `presenterDisconnected()` (bye, link lost, a new presenter joining) swap the screen slot for a drawn card;
  `latestPicture()` hands it out with a new seq so the recording picks it up. With no picture yet the feed stays Waiting.
- A `goto`/slide or a video frame clears the card (`setSlideImage`, `offerFrame`). A `hello` alone does not (Neel's review:
  the owner does not want a stale frame back); the page sends `goto` after `hello` for a PDF.
- The card: 1920x1080 (`PresentationRules.statusCardSize`), `#1A1A1A` (the meeting window sheet), white title "The
  presentation has stopped" / "The presenter disconnected", muted small line "It comes back when they start again.",
  system font like the other cards. Words and fractions are in `PresentationRules`; drawn by `StageCardDrawing.statusCard`.
- Words: status line "Presenter stopped the presentation" / "Presenter disconnected"; Presenter button Stopped /
  Disconnected; console "Presenter stopped" / "Presenter disconnected". Unknown control types are still ignored.

### Built: presenter page (S13)

`server/short-link/site/present/`: `index.html` is a stable bootstrap (Slate caches every file for a year, so it only fetches
`shell.html` and loads `present.css`, `rules.js`, `unzip.js`, `present.js` with `?t=<now>`); the page is `shell.html` + `present.css` +
`present.js`. Screens: code, asking the host, connecting (checklist, Try again on a failed first try), Connected (0.9 s, then on),
Choose what to present (with a resume strip after Stop), own-tab (open the deck, share that tab), presenting from a tab, and the dark
stage for PDFs and framed links. A header chip and four steps (Code, Host, Connect, Present) show where you are. Every start button
goes disabled with a spinner until it ends; calls to the service time out at 15 s.
**Stop (S13.4) keeps the WebRTC link.** It sends `{"type":"stop"}` on `control`, ends all capture tracks, leaves full screen and returns
to Choose; the old bye plus fresh offer cost seconds and made Start wait for Connected again. The browser's "Stop sharing" is the same
Stop. PDF: the deck stays loaded on both sides; Start sends `hello` then `goto` at the same slide (and re-uploads if the Mac lost it).
Link or tab: Start asks the browser to share again. **Private decks (S13.3):** the helper strip and a link on the Paste panel offer
"Present it from its own tab": `window.open(url, '_blank', 'noopener')`, then `getDisplayMedia` for a browser tab, then `hello` mode
`stream`. Pure rules (steps, connect and resume views, share options, what Stop keeps) are in `rules.js` with tests in
`server/questions/test/present.test.js`; `scripts/rtc-harness/drive.mjs` checks Stop/Start and the own-tab flow. Mac side of S13.5
(the "stopped" card) is not part of this change.

## S14 Start session, record from the console (owner, 2026-12-15)

"In the stage the button should not be Start Recording, it should be Start Session, and then I should be able to start
the recording from inside the console."

- S14.1 Home's button in Stage reads **Start Session** (help: "Brings up the picture and opens the Stage console, full screen.
  Nothing is recorded until you press Record there."). The menu bar item and the start shortcut say and do the same in Stage.
  Record mode is unchanged (Start Recording, countdown, take).
- S14.2 Start Session builds the picture exactly as Record does (`RecordStartFlow` buildPicture), then stops: no
  countdown, no take. The phase is a live record session with no take (`SessionPhase`: session `.live(.record)`, take
  `.none`; this state already exists between a take saving and the session ending). The island shows one step
  ("Picture") and folds.
- S14.3 The Stage console page opens once the session has settled (the picture is up and the start has ended, not at the moment
  the picture appears, so the island and the window never move together) and is the session's one surface; the main window
  does not step aside, it becomes the page and fills the screen. Presenter, questions, sources, sound and the picture all
  work before any recording.
- S14.4 The console's top bar has the take controls:
  - not recording: a red **Record** button (the countdown from Settings runs on the island as today, the microphone
    check included); the time area says "Not recording".
  - recording: REC and the time, **Pause/Resume**, **Stop recording** (two-step, like End: "Stop recording?" Keep
    recording / Stop and save). Stopping saves the take as its own session folder (as a Record take is today) and
    the session stays up, so Record again makes a second take.
  - always: **End session** (two-step; with a take rolling it says "End the session? The recording is saved."), which
    saves any take, puts the picture away and brings Home back.
- S14.5 Going Back from the console page while the session is up with nothing recording shows Home with its live row (session
  running, **Open console**, **End session**); while a take rolls the pill stands in as today.
- S14.6 Saved takes ask the usual after-recording question per take (as Record does today).
- S14.8 (owner, 2026-12-15) Every Stop recording and End session, from the console, a co-host, the menu bar, a shortcut or the pill, asks with the countdown question through `requestEnd` (studio-recording R101a); a co-host's press arms it and their "Are you sure?" confirm answers it. One confirm view draws every such ask, with the draining countdown fill on the confirm button: the console's bottom bar included, and the co-host page's mirrored ask and own "Are you sure?" (S14.8, owner: "all confirmation end sequences should have that countdown effect").
- S14.7 (owner, 2026-12-15) "People should not be able to post questions until the session starts. Until then they should see a
  waiting to start session interface." Entering Stage only makes sure the Mac's room exists and its key works, without
  opening it (the code shows, the presenter can join). Start Session opens it (a fresh empty list) and starts the list;
  End session, leaving Stage and quitting close it. The Questions pop-out and the console's questions area show the code and
  "Questions open when the session starts." instead of the list before then, with Start fresh hidden; the join card switch
  stays usable. (The audience page's waiting screen is the server side.)

### Built: Mac side (S14)

- **Start Session (S14.1, S14.2).** Home's button in Stage reads Start Session (no red dot; help from `StageSessionRules`).
  The flow is `RecordStartFlow(takes: false)`: buildPicture, then `finish` straight away (stage `.sessionUp`), no countdown and no take;
  the island lists one step, "Picture". The phase is a live Record session with `take == .none`. `RecordSessionHost.startsWithTake`
  is `meetingMode != .stage`; `sessionIsUp()` (Stage only) opens the questions room. Record mode keeps `RecordStartFlow()`
  (`takes: true`), its two steps and every call order (proved by the old tests plus `testRecordStartDoesNotAnnounceASessionWithoutATake`).
- **Take control (S14.4).** `RecordSession.startTake()` runs microphone ask, sound probe, island countdown, sound check, `beginTake`
  (the shared `countdownStep()` is also what Get ready uses), refused unless `SessionRunRules.mayBeginRecordTake`. A cancelled
  countdown or a failed take leaves the session up. `endTake()` saves the take, keeps picture and session, and calls
  `recordingFinished(path:)` (the after-recording question per take, S14.6). `stopSession()` (End session) saves a rolling take,
  waits for a take still starting, tears down and calls `sessionEnded()` (closes the questions room, then restarts the
  presenter's run because the server's close ends the presenter room). Coordinator: `startStageTake()`,
  `confirmStopStageRecording()` ("Stop recording?" Keep recording / Stop and save, ask `.stopStageTake`), `confirmStopTake()` is
  End session in Stage ("End the session?" plus "The recording is saved." while a take rolls, ask `.stopTake`).
  The record shortcut in a Stage session between takes starts a take; with one rolling it asks "Stop recording?".
- **Console (S14.3 to S14.5).** `StageConsoleRules.surface` (pill only while a take rolls and another page than the console is up).
  `RecordSession` calls `startSettled()` once the start task has ended; the coordinator then runs `openStageConsole()`
  (`StageSessionRules.opensConsolePage`). The main window never hides for Stage (`mainWindowLiveSignal` is nil). Not recording is a
  red Record button; recording is REC and time, Pause/Resume, Stop recording; always End session. Back leaves the page with
  `stageLiveRow` on Home (End session, Open console).
  Fixed with it: a Record press while a Record-style start was still building its picture read as a meeting's Record press and
  ran the 3-2-1 and a take (`SessionRunRules.recordPress` now takes `phase.isRecordMode`).
- **Questions (S14.7).** `QuestionsService`: `start()` checks the room only; `openSession()` / `closeSession()`; published
  `sessionStarted`. Words and checks in `QuestionsRules` (`waitingText`, `showsList`, `showsStartFresh`, `checkOutcome`).
- **S15 One address for people.** (Superseded 2026-12-18: the pages are served by the AppSail app again and `greenroom.onslate.in` is a redirect only, see `server/short-link/README.md`.) The audience page moved from the AppSail app to Slate: `https://greenroom.onslate.in/ask/`
  (`server/short-link/site/ask/`, bootstrap + `shell.html` like `present/`). The QR code encodes `/ask/#<CODE>`
  (`QuestionsRules.joinLink`, one `pageOrigin` constant). AppSail stays the invisible API (questions, live updates, presenter
  signalling, mirror) and answers `GET /` and `/<CODE>` with `302` to the new page, so old QR codes still work. The page calls the
  API cross-origin with `text/plain` JSON bodies (no preflight). The duplicate page files were removed from AppSail.
- Words are in `StageSessionRules` and `QuestionsRules`, tested in `StageSessionRulesTests`, `QuestionsRulesTests`, `StageConsoleRulesTests`,
  `RecordStartFlowTests`, `RecordSessionTests`. The menu bar has no start item when idle (its Stage item opens Home in Stage), so
  nothing there changed; the in-session menu's Record rows act on takes.

### Built: calm presenter page (S13.6)

The presenter page (`server/short-link/site/present/`) no longer looks like a configuration form. Every screen is one centered
column, at most 420 px wide, in the audience page's rhythm: the Greenroom mark, a short bold heading, one quiet line, one lime
button. Light only (off-white page, white cards, lime fill with dark text, lime never as text).
- **Removed:** the Code / Host / Connect / Present timeline (`Rules.stepStates`, `STEPS`), the "01 · Join" eyebrows, the "What happens
  next" column, the explanatory paragraphs, the Home link and the role label. The header is the logo, plus a small connection dot
  (`#chip`, its words kept for screen readers) on Choose, own-tab and Presenting only. `Rules.knockHead` is gone: the knock heading
  is `Rules.knockView(state).title`.
- **Join:** mark, "Present on the audience screen", "Enter the code from Greenroom.", six code boxes (the audience page's behaviour:
  auto-advance, paste fills all, upper case), "Your name (optional)", "Ask to present". A hidden `#pcode` holds the joined value;
  setting it and firing `input` fills the boxes (the harness does this). No auto-submit, so the name stays optional.
- **Waiting:** pulsing mark, "Waiting for the host to let you in…", code and name in one small line, text Cancel. Declined or no
  answer: same place, one line and Try again (the mark stops pulsing).
- **Connecting:** the mark in a turning ring, "Connecting to the Mac…"; on success the ring becomes a lime circle with a dark check
  and "Connected", then (after 1 s) the page moves on by itself. Problem: one line and Try again.
- **Choose:** two equal cards, "Upload slides" and "Present a link"; the link card reveals the URL field and the share button in
  place, with "Present it from its own tab" as a small link. After a Stop a single-line card sits on top: the deck and slide, the
  Start button ("Start again from slide 5" / "Present it again") and a × to remove it.
- **Kept exactly:** knock and its timeouts, `sessionStorage` rejoin, Stop/Start keeping the link, resume at the slide, the
  private-deck own-tab flow, per-browser `Rules.sharePick` / `shareButton`, auto full screen, the stable bootstrap `index.html`.
  The stage no longer has any dark-green tint (cards are neutral `rgba(20, 20, 20, .9)`).

## S15 The screen: the presenter's screen or the host's own slides (owner, 2026-12-15)

Two separate choices, in two rows of the console (and of the co-host page): the **layout** (how the recording is arranged) and the
**screen** (what the screen slot shows). Picking one never changes the other.

- S15.1 The screen row starts with a card for the presenter's screen ("Presenter’s screen", whatever the presenter is sharing),
  then the host's own slides, then an **Add slide** tile (file picker, several at once; files dropped on the row too).
  PNG, JPG and HEIC pictures and PDFs are accepted; anything else is ignored. A PDF becomes one slide per page, drawn by PDFKit on
  white and fitted inside 1920 x 1080 with the page's own shape.
- S15.2 Each slide is its own card with its picture and a clean name: a random hash prefix and the extension are dropped
  ("32210dd9f484-IMG_1586.png" is "IMG_1586"; a PDF of several pages is "Intro · 1", "Intro · 2"); a name that means nothing is
  "Slide 1", "Slide 2" by its place. (`OwnSlideRules.displayTitle`)
- S15.3 Exactly one card of the screen row is lit: the **screen source**. Pressing a slide makes it the source; pressing the
  presenter's card makes the presenter's screen the source. The layout row (Corner camera, Side by side, Camera large, ...) lights
  exactly one layout and changes only the arrangement. Removing the slide that is the source falls back to the presenter's screen.
- S15.4 The source fills the screen box of every layout, letterboxed on the Stage background, never stretched; a layout with no
  screen box shows none. There is no per-slide camera: the camera is the layout's.
- S15.5 One entry point: `applyOwnSlide` puts the source into the screen slot the presenter's slides fill
  (`PresentationFeed.setOwnSlide`, checked before the presenter's picture) and makes the share the Presentation. The director is not
  told anything: it never sees the slide (the old `ownSlideLookChanged` is unused). No second renderer.
- S15.6 Own slides stay until removed: each picture is copied into Application Support/Greenroom/OwnSlides (a PDF page as its own
  PNG) with a small `index.json`. They do not depend on the presenter's laptop and need no network. A file that went missing drops
  its slide when the list loads. Ending Stage takes a slide off air.
- S15.7 Each slide is decoded once, when added or loaded (at most 1920 on the long side, upright), into a CGImage and a
  CIImage; making one the source only hands the compositor the ready picture, so no frame decodes anything.
- S15.8 The room screen (Projector) shows the screen source: while an own slide is the source the Projector draws that same slide,
  read from the same feed (`PresentationFeed`), whatever the layout shows; back on the presenter's screen it shows what it showed
  before. Pure rule `RoomScreenRules.picture` (tested). Question/join cards keep S9.9 (the Mac draws them while the Projector is open).
- Built: `App/Stage/OwnSlideRules.swift` (pure, tests `OwnSlideRulesTests`), `App/Presentation/OwnSlides.swift` (store),
  `App/CoordinatorController+OwnSlides.swift` (`applyOwnSlide`), the two rows in `StageConsoleView.layoutsRow`, the co-host page's
  `layouts` and `slides` sections.
  Not yet: the join / question cards the Mac draws over the presenter's slides are not drawn over an own slide.
- S15.10 The presenter's page shows the screen source too (owner, 2026-12-16: "a different PNG slide ... should change what is on the
  presenter's screen"). While an own slide is on air the page shows it full bleed (contain, black around) above its own content in every
  way it presents (room screen, PDF, link, HTML deck, own tab) and, on "Choose what to present", small inside the page with the line
  "Showing a slide from the host" (full screen is never forced there). "Presenter's screen" takes it off and the page is where it was.
  Question and join cards stay above it: the page draws the room's copy while the Projector is closed, the Mac draws the recording's
  and the Projector's (`CardOwnerRules.decide(... pageShowsSlide:)`: macDraws true, pageDraws `!projectorOpen`; an older page, which
  never says it can show the slide, keeps the old rule and its console note). The page's capture may hold the host's slide, so while
  the slide is on air and 0.6 s after, the Mac keeps no frame or still from the presenter's video (`HostSlideRules.ignoresPresenterVideo`)
  and switching back never shows a frame with the slide in it. Transport and page rules: stage-webrtc.md S21.

## S16 Home's preview in Stage (owner, 2026-12-15)

- S16.1 Stage has no Zoom meeting, so Home's LIVE PREVIEW has no Meeting view and draws no Meeting / Recording switch (one option
  is noise). One rule (`PreviewModeRules.modes(recordStyle:)`, read from Home's tab, `MeetingMode.isRecordStyle`): Meeting mode
  offers Meeting and Recording; Record and Stage offer the Recording only. A Meeting choice remembered from an earlier visit
  does not apply in Stage or Record (`PreviewModeRules.mode(recordStyle:remembered:)`), and is still there on return to Meeting.
- S16.2 The Recording view in Stage is the program's own picture, the one renderer: the presenter slot (the slides, or the
  "Waiting for the presenter" card) and the camera as the chosen layout places them; never the Meeting board's "Your screen share".
- S16.3 The name field says "Session name (optional)" in Stage and Record, "Meeting name (optional)" in Meeting
  (`PreviewModeRules.namePlaceholder`). Tests: `PreviewModeRulesTests`.

## S17 Layouts follow what is on stage (owner, 2026-12-16)

- S17.1 The sources on stage are every camera switched on plus the screen slot. The Presenter card has a "Screen on stage"
  switch (default on); off leaves the screen out of every layout. The screen slot shows whatever the Screen row picks.
- S17.2 One pure rule, `StageLayoutRules`: from the screen switch and the ordered cameras on (two at most: the app-wide maximum, `RecordCameraRules.maxCameras`) it gives the pre-made
  layouts, each a name plus rects (0...1) back to front. Nothing on: none (the waiting card). Screen only: Full screen. One
  camera: Full camera. Screen + 1: Corner camera, Side by side, Camera large (Record's geometry, mapped from
  `RecordLayoutRules`). 2 cameras: Side by side, Main + corner. Screen + 2: Cameras on the side, Corner cameras, Cameras large.
  Extra cameras beyond two are ignored by the rule.
- S17.3 When the set changes the chosen layout id is kept if the new set has it, else the first. The card thumbnails and the
  program's design are drawn from the same rects (`StageLayoutRules.design`).
- S17.4 By hand: on the console's picture and on Home's Stage preview a box is dragged to move and by a handle to resize (the
  same `PreviewArranger` as Record). The result is an override keyed by (source signature, layout id), saved in
  `stageLayoutState`. The selected card shows "Edited" and a Reset link drops the override. Home's Layout tile and panel read the
  same value.
- S17.5 The program draws exactly those rects: `ProgramInputs.stageLayout` -> `ProgramDirector.recordShot`. Record mode is
  unchanged.
- S17.6 Two cameras is the maximum anywhere in the app (`RecordCameraRules.maxCameras`). The rule ignores a third; the
  console's Cameras list fades the switches that are off while two are on, with the reason "Two cameras at most. Turn one off
  first." (`.unavailable(because:)`); Home's Camera pop-out says the same through `RecordCameraRules.tap` (`.full`).
- S17.7 In the editor (done 2026-12-16): the Picture section shows these same cards for the sources the take recorded
  (`LayerEditRules.cards`), and a card puts every layer there at the playhead or for the whole take (editor-layers L6). A
  Stage take writes its screen, camera and second camera as separate files like a Record take.
- Tests: `StageLayoutRulesTests`.

## S18 Network change (owner, 2026-12-16)

A Wi-Fi switch, a router restart or a dropped link must not leave Stage hanging for minutes. One watcher, every connection reacts.

- S18.1 One signal: `NetworkPathWatch` owns the only `NWPathMonitor`, waits 1 s for updates to settle, and asks `NetworkChangeRules.decide`
  (Foundation only, tested): `lost` (online then not), `returned` (not then online), `changed` (still online, other interface set or other
  Mac address), or nothing. The phone-camera server subscribes to it instead of running a monitor of its own.
- S18.2 `returned` and `changed` make presenter signalling (`PresenterRTC`), co-hosts (`CoHostService`) and questions (`QuestionsService`) cut
  what they are waiting on (the backoff sleep, or the live stream and its polling), reset the failure count to zero
  (`StageSignalRules` / `QuestionsRules.failuresAfterNetworkChange`) and reconnect at once, resuming from their last sequence number.
  (`NetworkKick` is the plumbing: every wait and stream of those loops runs through it.)
- S18.3 The questions stream is cut after 60 s of silence (`QuestionsRules.streamIdleTimeout`; the service beats every 20 s), not an hour.
- S18.4 Warnings for the host. Presenter signalling or the co-host connection failing for 5 s (`StageSignalRules.outageIsLong`) shows the
  problem line it already has ("Can’t reach the presenter service. Trying again.", the Co-hosts line) in its usual place (Presenter pop-out,
  Co-hosts section); it clears when the service answers. With no network at all the line is `NetworkChangeRules.noNetworkLine` ("No network.
  Presenter, co-hosts and questions will come back when it returns.") at once, in those places and on the Questions line.
- S18.5 No frozen presenter frame: while ICE is `disconnected` after having been connected, the screen slot shows the "The presenter is
  reconnecting" card (`StatusCard.reconnecting`, `PresentationFeed.presenterReconnecting`) instead of holding the last picture; a stopped or
  disconnected card already up is left alone. ICE `connected` (or the next picture) takes it away. The presenter's page rejoins by itself; no ICE restart.
- S18.6 Phones. When the Mac’s address changes and a phone camera has been connected, the console’s Cameras section shows "Your Mac’s address
  changed. Scan again on each phone." with a "Show code" button that opens the pairing sheet (no sheet pops up by itself, no focus is taken).
  Opening the sheet clears it. The certificate is made for one address (noted in `wifiCameraIdentityIP`); at a different address the HTTPS
  listeners reopen with a new one (`WifiCamIdentity.isStale`), so a new phone does not meet a name mismatch on top of the usual warning.
- Tests: `NetworkChangeRulesTests`, `StageRTCRulesTests`, `QuestionsRulesTests`, `PresentationRulesTests`.
- Not run live: a real Wi-Fi switch (nothing touched the network settings), a phone after an address change, the host's lines on screen.
  The local presenter page on the phone-camera server has no line of its own (its QR refreshes as before).

- S10.9 (owner, 2026-12-18) With the Projector open, presenters get a share-only flow (Share, then Live) instead of the big-screen set-up; the Projector waits for its display when it is unplugged and returns when one is back. See stage-webrtc.md S27.
