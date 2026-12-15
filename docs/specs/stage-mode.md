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
  Slides 3 of 12 / Streaming a link / Presenter left (last slide kept on screen, never black).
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
    folder; the Mac unpacks it, serves it on the same local address, and the page plays it
    live and streams it exactly like a link.
  - S7.2 The page always has a top layer above the slides that the Mac can fill or clear
    (a card with a title and body). It is the hook for audience questions later; nothing
    in the Mac's interface uses it yet.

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
  - S9.5 Code server/questions/; host actions need the session's host key; rate limits per
    device; sessions expire after 24 hours.

## Not in this round
Slide audio/video sound from the link stream; Keynote/PPTX conversion; presenter notes or
a timer on the presenter's side; more than one presenter at a time.
