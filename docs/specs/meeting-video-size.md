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
- R2 If Zoom sends no size change within 5 seconds of sending starting, the
  log says which size is still in use and whether it came from memory.

Not covered: the first meeting after launch has no memory (not seen to fail:
every first meeting got the lower offer). Untested in a live meeting.
