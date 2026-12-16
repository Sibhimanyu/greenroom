# One owner for what the meeting gets from me

Whether the owner's video is stopped in Zoom, and the owner's own share and its delivery, are answered and changed by one module, **Meeting output**. It reads the Meeting setup's in-use values (ADR 0004), the session phase and Zoom's reports, holds the state that used to be loose coordinator fields (`videoStopped`, `syncingCameraFromVideo`, `ownerStoppedVideoThisMeeting`, `autoStartedVideoThisMeeting`, `lastZoomVideoWanted`, `shareChannelState`, `lastShareDeliveryState`), and publishes one status every surface reads. Inside it a pure reducer takes events and returns commands; a driver in the coordinator performs them against Zoom, and tests feed the reducer event sequences.

We chose this over more "one answer" patches because R30.1, R90 and R114 were each a bug in the glue between tested rules and Zoom, not in a rule: the rules were pure and tested, the state machine around them was not. The architecture review of 2026-12-16 found 64 of 138 rules fixes that month also had to change the coordinator.

The Meeting setup stays the one owner of what the owner *wants* (camera state, what's shared, saved and for this meeting). Meeting output owns only what Zoom is *doing* and how to bring the two into line; it changes the Meeting setup only through its existing door (camera follows Zoom, share stop for this meeting). The share target's own memory (`targetBeforeWhiteboard`) stays with the share target.

It ships behind a silent comparison first (DEBUG only): the reducer runs next to the old path and logs where they disagree, and takes over only after one real meeting shows they agree. Spec: [meeting-output.md](../specs/meeting-output.md).
