# Meeting video size

Owner report, 2026-11-29: in a meeting with a second person "the feed from my
screen was zoomed in", in Greenroom's meeting window and on the other device.
The recording was whole. Cause: Zoom's setup offer was 1920x1080 and the usual
lower offer (640x480) never came, so 1920x1080 went out and Zoom showed only
its centre third.

- R1 At setup, Greenroom starts from Zoom's offer unless an earlier meeting in
  this run was lowered by Zoom to a smaller suggestion; then that lower offer
  is used until Zoom sends a new one in this meeting. A new offer from Zoom
  always wins and is remembered.
- R2 If Zoom sends no size change within 2 seconds of sending starting,
  Greenroom lowers the picture itself: to the remembered lower offer, else to
  640x480 (sizes offered up to 640x480). Seen every time a meeting started
  with video off and Greenroom turned it on (12:08 and 12:28, 2026-11-29; the
  personal room has "Your video on" off). A later offer from Zoom still wins.

- R3 One pure state machine, `MeetingVideoSizeNegotiation`, decides the size
  to send. It is fed events (setup, property change, start send, stop send,
  uninitialize, quiet timeout, "Greenroom turned the host's video on", health
  tick) and answers with the size to send and a plain-words reason for the log.
  It has no clock and no SDK; `ZoomVideoSender` only turns callbacks into events,
  applies the answer and schedules `quietDeadline`. Behaviour is R1 and R2 plus:
  16:9 pictures are letterboxed into a 4:3 offer (`StageVideoSizing.choose`);
  a change before, during or after stop/start churn wins; stopping cancels the
  quiet wait; a re-setup after uninitialize starts afresh (the remembered offer
  stays); "video turned on" only makes sure the wait for Zoom's change runs.
- R4 Every meeting's real "Meeting video:" callbacks (sizes and times only) are
  kept in `Tests/Fixtures/meeting-video/sequences.json`, extracted from the
  session log by `scripts/extract-video-size-fixtures.py`, and replayed through
  the machine: no meeting ends larger than Zoom's last offer allows (alone and
  chained through the remembered offer), no replay warns, and the 12:08 and
  12:28 meetings of 2026-11-29 go from 1920x1080 at the start of sending to
  640x480 within the quiet window.
- R5 The remembered offer is stored (UserDefaults `meetingVideoRememberedOffer`,
  text such as `320x180@25,640x480@25;640x480@25`; internal, excluded from
  settings transfer in `SettingsCatalog`) and read at launch, so a first meeting
  after a relaunch starts at what Zoom last lowered to. Unreadable text is ignored.
- R6 Greenroom always sends the host's picture, so a meeting set to start with
  the host's video off only causes the off-to-on churn. Before a meeting is
  started from Greenroom (instant, scheduled, personal room by its PMI id),
  `settings.host_video` is read and, if not true, patched to true
  (`HostVideoRules`, `CoordinatorController.ensureHostVideoBeforeStart`). At
  most 4 s; any failure is logged and the start goes on.
  R6.2 The meeting panels have no "Your video on" toggle (docs/specs/meeting-edit-sheets.md R4.4).
- R7 Health check: while sending, if the size sent is larger than Zoom's last
  offer allows, or larger than 640x480 with Zoom having sent no size change,
  for over 3 s, one line starting "WARNING:" and naming meeting-video-size R7
  goes to the session log (once per setup), so the next occurrence can be
  diagnosed from the log alone.
- R8 Low quality, said out loud (owner, 2026-12-11: "why is the clarity so low?").
  Every meeting since 2026-11-29 set up at up to 1920x1080, then Zoom took it back
  to 320x180/640x480 a few seconds after joining, so everyone saw 640x360 with bars.
  R8.1 Before every connect Greenroom turns on Zoom's own HD video switch
  (`enableCatchHDVideo(true)`, persisted by the SDK, off by default) and logs what
  it reads back.
  R8.2 When, in a meeting, Zoom's offer has nothing 720 tall or more
  (`MeetingVideoQualityRules`), one island toast per meeting says the picture is
  low quality and where to turn on HD video in the Zoom account, and one log line
  names the size. The account's HD setting (and plan) is Zoom's to decide;
  Greenroom cannot read it reliably, so Zoom's offer is the evidence.

Untested in a live meeting.
