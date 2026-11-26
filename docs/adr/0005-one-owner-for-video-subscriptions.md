# One owner for all video subscriptions

Status: proposed, not built. Version 1.8.4 took a smaller route (one shared subscribe throttle); see docs/specs/video-subscriptions.md.

Every remote video picture Greenroom draws (the Meeting window's stage and tiles, the meeting view windows, the self views) is asked for through one module, `VideoSubscriptions`. A surface says "show user U in this view at tier T", calls release when the place goes, and reads back one state for its placeholder. Only that module and its driver touch Zoom's video elements. Inside it, a pure reducer (`VideoPlan`) holds every rule: the order of SDK calls, app-wide pacing, the budget, the per-place state machine, recovery and the log. A driver performs its commands against the SDK, and a replay driver answers them from recorded logs in tests.

We chose this over patching each surface again because each of this month's video bugs was fixed in one surface and came back in another. Those bugs were a second subscribe refused as "too frequent", a 720p switch refused on a small view, an element made at avatar staying blank, and a crash from a watch held across SDK calls. The evidence (docs/specs/video-subscriptions.md, E3) shows that the rules are about the whole app, not about one surface. Zoom's limits are per client. One person can be held in two places. "Too frequent" counts every request on an element. And whether a picture draws can only be judged by one honest signal, which has to be built once. Five surfaces with their own watches, backoffs and judges cannot keep those rules together.

The cost is a rebuild of every video surface, done in phases behind the replay tests, and one more layer between the surfaces and the SDK. We accept that the surfaces can no longer special-case their own video. A need that differs (the self view's tier, the stage's priority) becomes an argument to `show` or a rule in the plan, never a second path to the SDK.

Shares (`ShareViewer`) and our own camera (`ZoomVideoSender`) stay outside: they are different SDK objects with different limits.
