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

Untested in a live meeting.
