# Video subscriptions

One owner for every remote video picture Greenroom draws: the Meeting window's
stage and tiles, the meeting view windows and the self views. Words follow
[GLOSSARY.md](../../GLOSSARY.md). Statuses follow [the spec rules](README.md#status).

> **Where this stands (2026-11-29, evening):** the one owner (`VideoSubscriptions`, `VideoPlan`) is still a plan. Built on the existing per-surface code, from the owner's report "the video load up time is sometimes too long": the first ask is the `userid` alone and a tier change waits 4 s (R2.7, E3.12), a code 7 is asked again after 2 s instead of 8 s and never on an element the pixels show drawing (R7.6), closed windows keep their elements warm for 60 s (R12), empty Multi-speaker places say "Waiting for someone to speak" (R13), and every view-window element logs its time to the first drawing (R8.6, `scripts/video-first-drawing.py`). The pure rules are in `App/Zoom/VideoSubscriptionRules.swift` and `VideoDrawing.swift`; see [Status, 2026-11-29](#status-2026-11-29). Version 1.8.4 shipped 9ee64ee before that (code 7 means slow down; one shared subscribe throttle).

Owner decision, 2026-11-26: a proper redesign. Research first, then a live probe
meeting, then one owner for all video, built test-first. This file holds the
evidence (step 1), the probe (step 2) and the design (step 3).

## Evidence

What Zoom's Meeting SDK for macOS really does with custom UI video, from four
sources. Each claim carries one mark:

- **proven**: our own logs or the SDK's own files show it, with the lines cited.
- **documented**: Zoom says it (SDK headers, Zoom docs, a Zoom staff answer).
- **community**: a forum answer not marked as Zoom staff.
- **guessed**: our reading. The probe (below) is there to turn these into proven
  or false.

SDK: `Vendor/ZoomSDK/ZoomSDK.framework`, version 7.1.5 (84750), from its
`Resources/Info.plist`. Logs: `~/Library/Logs/Greenroom-video.log` (3,078 lines,
2026-09-27 to 2026-11-26 02:27Z, never rotated: there are no older copies) and
`~/Library/Logs/Greenroom-session.log`. Zoom's own SDK logs
(`~/Library/Logs/ZoomSDK/*.log.gz.zenc`) are encrypted and could not be read.

### E1. What the SDK gives us (headers)

From `ZoomSDK.framework/Headers/ZoomSDKVideoContainer.h` and `ZoomSDKErrors.h`:

- E1.1 An element (`ZoomSDKNormalVideoElement`) has `userid`, `setResolution:`,
  `resize:`, `showVideo:`, `subscribeVideo:` and `getDataType`. Every call returns a
  `ZoomSDKError` (0 Success, 1 Failed, 8 TooFrequentCall, ...). (documented)
- E1.2 The container delegate has three callbacks and no others:
  `onRenderUserChanged`, `onRenderDataTypeChanged` (None 0, Video 1, Avatar 2) and
  `onSubscribeUserFail` with a `ZoomSDKVideoSubscribeFailReason`. (documented)
- E1.3 The fail reasons are 0 None, 1 ViewOnly, 2 NotInMeeting,
  3 HasSubscribe1080POr720P ("Cannot subscribe to additional streams at that
  quality"), 4 HasSubscribe720P, 5 HasSubscribeTwo720P ("Maximum limit reached"),
  6 HasSubscribeExceededLimit, 7 TooFrequentCall ("The subscription requests were
  made too frequently in a short period of time"). (documented, `ZoomSDKErrors.h`
  lines 1780 to 1799)
- E1.4 Render resolutions are None, 90p, 180p, 360p, 720p, 1080p
  (`ZoomSDKVideoRenderResolution`, lines 1730 to 1743). (documented)
- E1.5 There is no first-frame, render-start or video-size callback for custom UI
  elements. The only frame-level callbacks are on `ZoomSDKRendererDelegate`
  (`onSubscribedUserDataOn`, `onRawDataReceived`), which is raw data. (documented by
  absence: every public header was searched)
- E1.6 Raw data is not open to Greenroom: "Raw video licence (in meeting): no
  (ZoomSDKError_NoLicense = 21)" on every meeting start (session log, for example
  2026-11-26T02:11:55Z). So `ZoomSDKRenderer` is no drawing signal for us. (proven)
- E1.7 Weaker hints that exist: `ZoomSDKMeetingService getUserVideoSize:` ("the
  size of user's video"), `onUserVideoQualityChanged`, `onVideoStatusChange` (any
  user), `ZoomSDKASVStatisticInfo.recvFps` (whole meeting, not per element).
  (documented; what `getUserVideoSize` reports for a remote user is not known; the
  probe logs it)
- E1.8 The SDK binary has `-[ZoomSDKConfVideoRender updateSubscribeVideoSize]`,
  `onVideoSizeChanged:` and the strings "update video size failed.
  IsUserSubscribed" and "[ZoomSDKVideoContainer::onCustomVideoSubscribeFail],
  fail_reason:%d, size:%d". So the SDK re-sizes a subscription itself when an
  element's view changes size. (proven that the code exists; when it runs is
  guessed. It sits in Zoom's C++ video layer, which we could not decompile here.)

### E2. What Zoom says (docs and forum)

- E2.1 The concurrent limits on a desktop client: at most 1 x 1080p, or 2 x 720p,
  and "SDK does not support mix of Full HD and HD" (1080p plus any 720p fails);
  4 x 360p, 17 x 180p, 34 x 90p, with "One 360p = Eight 90p" and "One 180p = Two
  90p". Zoom staff, https://devforum.zoom.us/t/zoom-meeting-windows-sdk-video-resolution-limits/121674 ;
  the same table, plus "self video ... does not count towards these limits", on
  https://developers.zoom.us/blog/concurrent-video-streaming-limits-desktop-sdks/ .
  (documented) Read together, the small tiers share one pool of 34 "90p units"
  (360p = 8, 180p = 2, 90p = 1): four 360p streams already use 32 of them.
  Greenroom's `VideoBudget` counts each tier on its own, so it would allow 4 x 360p
  and 17 x 180p at once. (guessed: the weights are documented, the shared pool is
  our reading)
- E2.2 The same blog maps a view's height to the resolution the SDK picks by
  itself: 850 or more 1080p, 720 or more 720p, 360 or more 360p, 180 or more 180p,
  under that 90p. It does not say points or pixels, or whether it covers custom UI
  elements. (documented)
- E2.3 Windows header for `SetResolution`: "Once you specify the value, the
  resolution will not change even the size of the element is changed. Specify a
  bigger resolution may cause subscribing fail."
  (`customized_video_container.h`, read from a mirror,
  https://github.com/LetsDoVideo/feeds/blob/main/zoom-sdk/h/customized_ui/customized_video_container.h ).
  So before a `setResolution`, the size of the view decides. (documented, Windows)
- E2.4 "Too frequent": "frequency limits for subscribing, unsubscribing, and
  switching resolutions"; "switching the resolution is also subscribing"; for one
  user, subscribe/unsubscribe "with an interval of 30ms"; across users "50 within
  20ms". https://devforum.zoom.us/t/attendee-video-sometimes-is-not-shown-in-android/124079
  (community: the author has no staff badge and the numbers look like Video SDK
  v2.1.5. Treat the 30 ms as a hint, not a rule.)
- E2.5 The same user in two elements: "multiple subscriptions to the same user
  would still have to count separately toward bandwidth limitations". Zoom staff,
  https://devforum.zoom.us/t/the-same-user-id-for-several-zoomsdknormalvideoelement/65911 .
  So it is allowed and costs twice. Nothing says a second one steals the first.
  (documented in part)
- E2.6 No "subscribe succeeded" or first-frame event: a Zoom staff answer calls it
  a backlog request, "unlikely that it will be coming in the short term".
  https://devforum.zoom.us/t/workaround-for-the-error-with-the-number-6-while-video-subscribing/50891
  (documented, 2021)
- E2.7 Code 6 means "exceeding the bandwidth limit of concurrent streams", set by
  Zoom's servers; recovery is cleaning elements before adding more. Zoom staff,
  https://devforum.zoom.us/t/zoomsdknormalvideoelement-displays-no-video-in-some-cases/44029 .
  (documented)
- E2.8 No release note for Meeting SDK macOS or Windows from 6.7.5 to 7.2.5
  mentions subscribe, TooFrequentCall, setResolution, 720p or 1080p. (not found)

### E3. What our logs show

**E3.1 Every refusal is code 7.** 94 `SUBSCRIBE FAIL` lines, all code 7; three are
the same refusal repeated in the same second. Codes 3 to 6 (the quota codes) never
appeared, in any meeting. (proven) Greenroom has never held more than one remote
person at 720p plus a few 180p tiles, so the quotas were never reached; that they
never fire says nothing about where they are. (guessed)

**E3.2 Before 2026-11-23 07:36Z (344e42b), every refusal followed an explicit
`subscribeVideo(YES)` on an element whose `userid` was already set.** 88 of 88,
each within the same second as the ask (table T1 below). Where the data type was
logged it was already Video or Avatar. (proven) Setting `userid` subscribes on
macOS; a second ask on the same element is "too frequent". (proven by the 88)

**E3.3 After the fix, every refusal followed a `setResolution(720p)` that returned
0, on a remote user, on a view 333 pt tall.** Six refusals (T2). Every
`setResolution(720p)` that returned 0 and was NOT refused was on a view 473 pt tall
(Active speaker, four times) or on the Meeting window's stage (four times, height
not logged, the window was 1280x800). (proven) See T3.

**E3.4 What separates them is the size of the view, not the timing.** The refused
and the accepted asks had the same gaps: an element made 0 to 2 s before, the last
element of the same slot released 1 s before (refused at 02:14:45Z after a release
at 02:14:44Z; accepted at 20:22:07Z after a release at 20:22:06Z). (proven) Our
reading, E2.2 and E2.3 together: setting `userid` subscribes at the size the view
has. A 333 pt view on a Retina screen is 666 px, under 720, so the SDK asks for
360p; our `setResolution(720p)` is then a second subscription to the same user
("switching the resolution is also subscribing", E2.4) and is refused. A 473 pt
view is 946 px, so the SDK already asked for 720p, and the same call changes
nothing. (guessed; consistent with all 13 cases. The screen's scale is not logged:
an AirPlay display at 1x was connected on 2026-11-25. The probe settles it.)

**E3.5 A refused element stays dark even though it reports Video.** 2026-11-26
02:14:15Z to 02:15:13Z: four Active speaker elements (7e2880, 752400, 751800,
7e2280) reported data type 1 after the refusal, were kept, and the owner saw a
dark tile with only "Murugan". (proven: log plus owner report) So the data type
follows the person's camera, not the frames reaching the element. (proven) A
refused size switch seems to leave the element with no stream at all. (guessed)

**E3.6 `setResolution` fails at once (returns 1) in two cases.**
- On the owner's own video: 39 of 39 first calls returned 1 (19 `FAILED
  step=setResolution code=1` lines before 2026-11-23, 20 `setResolution=1` lines
  after). Each of the 19 second calls returned 0. (proven) Own video does not count
  against the limits (E2.1), so this needs no retry. (documented plus proven)
- On a remote element while it shows an avatar: 3 of 3 (2026-11-25 10:14:34Z,
  20:18:00Z, 2026-11-26 02:14:11Z). (proven) Two of those three are the "blank
  after the camera started" case. (proven)

**E3.7 An element made while the person's camera was still starting stays blank
when the video arrives.** 2026-11-25 20:18:00Z: the stage element was made at
avatar (person admitted 3 s before), `setResolution` returned 1, the data type
turned to video 1 s later, and the owner saw a blank tile for minutes. (proven: log
plus owner report) Elements made while the video already flowed drew
(20:20:39Z, 20:21:12Z). (proven) Why: the avatar-time subscription was made at
whatever size the SDK chose with no resolution in force, and nothing asked again
when the video started. (guessed)

**E3.8 One person can be drawn by two elements at once.** 2026-11-26 02:15:01Z: the
stage asked for Murugan while a view window element still held him (`others=view
activeSpeaker/stage el=751800`); no refusal, and the owner saw the stage draw him.
2026-11-25 10:19:24Z: the same, no refusal (whether it drew was not reported).
(proven) The view element alongside was dark, but it had been refused 6 s earlier
on its own (E3.3), so this does not show a steal. Whether a second element takes
frames from the first is not shown either way. (open; probe P4)

**E3.9 Two elements for one person made in the same second were both refused.**
2026-11-25 10:16:26Z: the Active speaker element's `setResolution(720p)` (view
333 pt tall) and the stage's new element, same user, same second: two refusals.
(proven) Whether the stage's refusal was the same-second burst or the stage's own
size switch cannot be told apart. (open)

**E3.10 Open and close quickly is not refused by itself.** 2026-11-25
20:22:04Z to 20:22:12Z: three Active speaker elements, 2 to 3 s apart, each after a
release 1 to 3 s before: no refusal, and they drew (the owner's 20:20 to 20:22
report). 2026-11-25 12:37:53Z to 12:38:16Z: five self views 1 to 15 s apart: no
refusal. (proven) Below 1 s is not in the logs. (open; probe P1)

**E3.11 The layer tree is no drawing signal.** Four `NSViewBackingLayer` sublayers
appear before any subscribe (2026-11-16 17:27:55Z) and on every dark element
above. (proven) The view's `layer.contents` signature (`layerProbe`, ea7f2c9) has
never been logged in a meeting. (open; probe)

**E3.12 The refused request is the setResolution made 0 to 2 s after the
`userid`, and the same request 8 s later is accepted.** (2026-11-29 evening, from
the log up to 15:42Z, 3,697 lines; fixtures in
`Tests/Fixtures/video-subscriptions/first-asks.json`, cut by
`scripts/extract-video-first-ask-fixtures.py`, replayed by
`VideoFirstAskReplayTests`.) Since 344e42b, 48 remote elements (view windows,
stage, tiles) made a setResolution. There were 18 refusals, all code 7:
- 17 came in the same second as a setResolution that returned 0. 16 of those were
  asked 0, 1 or 2 s after the element's `userid` (whole log seconds, so under
  3 s); the 17th (T2 #89) at 94 s, in the same second as a new stage element for
  the same person (T2 #90, the 18th, the only refusal of a `userid` alone).
  (proven)
- A setResolution that failed at once (returned 1: own video, or an avatar)
  was never followed by a refusal. (proven)
- The refused setResolution asked again on the same element 8 to 10 s after the
  `userid`, the same tier, was accepted 10 times out of 10, including 720p on the
  370x333 pt Active speaker view that E3.4 said was too small for it. (proven)
- Accepted at 0 to 2 s: 24 setResolutions, mostly where the tier asked matched the
  view's size (the 473 pt Active speaker, the stage). (proven; that a matching
  tier is no switch is guessed, E2.4)
So E3.4's reading (the size decides, not the timing) does not hold: the size
decides whether a setResolution is a switch at all, and the timing decides
whether a switch is refused. Zoom counts the `userid` and a setResolution as two
subscription requests and refuses the second when it comes too soon. (guessed
from the above; the window lies between 3 and 8 s, P8 would measure it)
What this cost (`scripts/video-first-drawing.py --since 2026-11-23T07:36`): of 23
view-window elements, 12 drew after the first request (about 1 s); 6 were refused
and drew only after the 8 s wait (8 to 10 s); 5 were closed by the owner while
still refused.

### E4. Answers

| Question | Answer | Mark |
| --- | --- | --- |
| What code 7 means | Zoom saw a second subscription request for an element (or user) too soon. Counted: setting `userid`, `subscribeVideo`, a resolution switch, and an unsubscribe. A `setResolution` that matches the size the SDK already chose is not a switch. Asked 0 to 2 s after the `userid` a switch is refused; asked 8 s after, accepted. | documented (E1.3, E2.4), proven for explicit asks (E3.2) and for setResolution right after `userid` (E3.12); the window is between 3 and 8 s |
| Per-client 720p/1080p limits | 1 x 1080p, or 2 x 720p, never 1080p with 720p. | documented (E2.1) |
| Total subscriptions | 4 x 360p, 17 x 180p, 34 x 90p, weighted (360p = 8 x 90p, 180p = 2 x 90p); own video is free. | documented (E2.1); the shared pool is guessed |
| One user in two elements | Allowed; each counts against the limits. | documented (E2.5), proven to draw (E3.8) |
| Does a second subscribe steal the first | Not shown either way. | open (probe P4) |
| How a resolution change counts | It is a new subscription: it can be "too frequent" and it is counted at the new tier. Before any `setResolution`, the view's height picks the tier. | documented (E2.3, E2.4), consistent with E3.3; the thresholds in points or pixels are guessed |
| A reliable "drawing" signal | Zoom gives none for custom UI. Data type and layer count are not one. The best candidate is the pixels of our own window where the element sits, sampled twice. | documented (E2.6), proven negative (E3.5, E3.11); the pixel check is guessed until the probe runs |

### T1. Refusals before the fix (2026-09-28 to 2026-11-23 07:07Z)

All 88 lines follow an explicit `subscribeVideo(YES)` in the same second, on an
element whose `userid` was already set. 88 counts log lines, not distinct refusals:
before 2026-11-20 the routing looked owners up by user, so one gallery element's
refusal was logged twice, once as `gridTile` and once as `View window`
(2026-11-13 07:28:45Z and 07:28:49Z). Grouped (the full per-refusal table is
produced by the parser below):

| When (Z) | Owner | Refusals | What came before |
| --- | --- | --- | --- |
| 2026-09-28 01:24 to 02:31 | gallery tiles | 12 | explicit subscribe after `userid`; 1 to 4 tiles live |
| 2026-10-05 09:43 to 09:45 | gallery tiles | 6 | the same; 3 tiles at once in one second |
| 2026-11-10, 2026-11-11 | gallery tiles | 10 | the same |
| 2026-11-13 07:24 to 07:28 | gallery, Active speaker (720p) | 23 | the same; retries 4 to 8 s later refused again |
| 2026-11-16 08:12 to 17:30 | mini window, stage, tiles | 21 | the same; retries at 2 to 32 s refused again |
| 2026-11-20 17:41 to 17:46 | gallery, stage | 10 | the same; each fresh element refused too |
| 2026-11-23 06:19:32 to 06:19:52 | stage | 4 | the same; four fresh elements in 20 s, all refused |
| 2026-11-23 07:07:13, 07:07:26 | Active speaker, stage | 2 | the same |

### T2. Refusals after the fix

| # | Time (Z) | Owner | User | Refused request | View (pt) | Since the element was made | Last request app-wide | Same user, before | Live elements | Others holding the user | Owner saw |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 89 | 2026-11-25 10:16:26 | Active speaker | 16782336 | setResolution(720p) = 0 | 497x333 | 94 s (window not visible until then) | stage element made, same second | the same | 2 | stage el=3f0480 | not reported |
| 90 | 2026-11-25 10:16:26 | stage | 16782336 | `userid` on a fresh element | not logged | 0 s | Active speaker setResolution, same second | the same | 3 | view el=4c8480 | not reported |
| 91 | 2026-11-26 02:14:15 | Active speaker | 33556480 | setResolution(720p) = 0 | 370x333 | 2 s | its own `userid`, 2 s; the avatar element retired 2 s before | the same | 1 | none | dark |
| 92 | 2026-11-26 02:14:45 | Active speaker | 33556480 | setResolution(720p) = 0 | 370x333 | 0 s | release of el=7e2880, 1 s | the same | 1 | none | dark |
| 93 | 2026-11-26 02:14:55 | Active speaker | 33556480 | setResolution(720p) = 0 | 370x333 | 0 s | release of el=752400, 1 s | the same | 1 | none | dark |
| 94 | 2026-11-26 02:15:12 | Active speaker | 33556480 | setResolution(720p) = 0 | 370x333 | 0 s | stage retired 2 s before | the same | 1 | none | dark |

### T3. Every remote element since the fix

| Time (Z) | Owner | View (pt) | Data type when made | setResolution | Refused | Owner saw |
| --- | --- | --- | --- | --- | --- | --- |
| 2026-11-25 10:14:34 | stage | not logged | avatar | 1 (failed) | no | not reported |
| 2026-11-25 10:14:52 | Active speaker | 497x333 | video | 0 (720p) | yes (#89) | not reported |
| 2026-11-25 10:16:26 | stage | not logged | video | none (refused first) | yes (#90) | not reported |
| 2026-11-25 10:19:23 | stage | not logged | video | 0 (720p) | no | not reported |
| 2026-11-25 20:18:00 | stage | not logged | avatar | 1 (failed) | no | **dark** (blank for minutes) |
| 2026-11-25 20:20:39 | Active speaker | 505x473 | video | 0 (720p) | no | **drew** |
| 2026-11-25 20:21:12 | stage | not logged | video | 0 (720p) | no | **drew** |
| 2026-11-25 20:21:17 | stage | not logged | video | 0 (720p) | no | not reported |
| 2026-11-25 20:22:04 | Active speaker | 505x473 | video | 0 (720p) | no | drew (20:20 to 20:22 report) |
| 2026-11-25 20:22:07 | Active speaker | 505x473 | video | 0 (720p) | no | drew |
| 2026-11-25 20:22:11 | Active speaker | 505x473 | video | 0 (720p) | no | drew |
| 2026-11-26 02:14:10 | Active speaker | 370x333 | avatar | 1 (failed) | no | dark (retired at video, VideoArrival) |
| 2026-11-26 02:14:13 | Active speaker | 370x333 | video | 0 (720p) | yes (#91) | **dark** |
| 2026-11-26 02:14:45 | Active speaker | 370x333 | video | 0 (720p) | yes (#92) | **dark** |
| 2026-11-26 02:14:55 | Active speaker | 370x333 | video | 0 (720p) | yes (#93) | **dark** |
| 2026-11-26 02:14:57 | stage | not logged | video | none (window hidden 1 s later) | no | not reported |
| 2026-11-26 02:15:00 | stage | not logged | video | 0 (720p) | no | **drew** (while el=751800 held him) |
| 2026-11-26 02:15:12 | Active speaker | 370x333 | video | 0 (720p) | yes (#94) | **dark** |

Self views (the owner's own video, 27 elements this week) are left out: none was
refused and each `setResolution` returned 1 (E3.6).

**What the data supports:** code 7 follows a second request on an element: an
explicit subscribe after `userid` (88 of 88), or a 720p switch on a view too small
for 720p (6 of 6 after the fix). An element made at avatar, or refused, stays dark
while it reports Video. A second element for the same person can draw.

**What it does not support:** any number for "too quickly" (no refusal in the logs
was preceded by less than 0 s or more than 2 s, so no window can be read off);
whether the size threshold is points or pixels; whether a second element steals
frames; anything about the quota codes; whether a fresh element, or a retry on the
same element, ever recovers a refused one (every recovery in the logs was cut short
by the owner closing the window).

The parser that built T1 to T3 is `docs/specs/video-subscriptions/refusals.py`
(`python3 -I refusals.py <log> fails|elements`).

## Problem

Five places ask Zoom for video on their own: the Meeting window's stage
(`stageView`), its tiles (`participantView`), the view windows (`viewVideoView`),
the rail's self view (`makeRailSelfView`) and the self view window. Each makes its
own elements, sets its own resolution, keeps its own `ElementWatch`, backoff and
rebuild count, and decides alone whether its picture is "showing". They share one
0.5 s throttle and nothing else. Each bug this month (E3.2, E3.5, E3.7, and the
inout watch crash of 6bf9130) was patched in one place and came back in another.
The judge of "showing" was the data type, which E3.5 proves wrong.

## Goals

- One module, `VideoSubscriptions`, owns every element. A surface says "show user U
  in this view at tier T" and reads back one state. Nothing else touches
  `ZoomSDKVideoElement`.
- Every element makes exactly one subscription request in the normal case.
- A picture is called drawing only when our own window shows it drawing.
- Every case logged this week replays in a test, from the log lines.

## Non-goals

- Shares (`ShareViewer`) stay as they are: another element type, another limit.
- Our own camera (`ZoomVideoSender`) is unchanged.
- No raw data: the licence is not there (E1.6).
- Who is on the stage (`speakerToShow`, `RecentSpeakers`, spotlight, pin) is not
  decided here. The owner is told who; it decides how.

## Design

**The module.** `VideoSubscriptions` (App/Zoom/VideoSubscriptions.swift), one per
`ZoomMeetingSDKClient`. Its interface is three calls and one value:

```swift
/// Show `user` in `host` (a view in a window) at no more than `tier`. Called on every
/// layout pass; the same arguments again are free. A new user, host size or tier is a change.
func show(_ place: VideoPlace, user: UInt32, in host: NSView, tier: VideoTier)
/// The place is gone (window closed, tile off the page, person left).
func release(_ place: VideoPlace)
func releaseAll()
/// What the surface draws over the host: nothing, "Waiting for video", "Camera off",
/// "Video could not start". Published; surfaces never ask the SDK.
func state(of place: VideoPlace) -> VideoPlaceState
```

`VideoPlace` names where a picture goes: `.stage`, `.tile(user)`,
`.view(MeetingView, ViewSlot)`, `.railSelf`, `.selfView`. Everything else (the
order of SDK calls, pacing, the budget, recovery, the drawing check, the log) is
behind those calls. That is the depth: five callers lose about 900 lines of
element code between them (the deletion test: delete the module and the pacing,
budget and recovery reappear in every surface, as they do today).

**The seams.** Inside, a pure core and two adapters:

- `VideoPlan` (pure, SDK-free, AppKit-free): a reducer.
  `mutating func step(_ event: VideoEvent, at now: Date) -> [VideoCommand]`.
  Events: a surface's wants (show, release), SDK answers (a call's return code, a
  refusal, a data-type change, a user's video status), drawing samples, ticks.
  Commands: make, setResolution, setUser, show, release, sample, log. All the rules
  below live here, and the replay tests drive it.
- `VideoElementDriver` (protocol): performs commands and turns SDK callbacks into
  events. Two adapters, so the seam is real: `ZoomVideoElementDriver` (the SDK and
  the pixel check) and `ReplayVideoDriver` (tests: answers the way a fixture log
  says Zoom answered).

The container delegate (`onSubscribeUserFail`, `onRenderDataTypeChanged`) and the
action controller's `onVideoStatusChange` send every element event to the driver,
which finds the place by element. No other routing exists.

## Requirements

| R | Requirement | Phase | Status |
| --- | --- | --- | --- |
| R1 | One owner, `VideoSubscriptions`; the interface above | P3, P4 | planned |
| R2 | One request per element; the request order | P3 | planned (order waits on probe P6) |
| R3 | App-wide pacing | P3 | planned (numbers wait on probe P1, P8) |
| R4 | One person in several places | P3 | planned (waits on probe P4) |
| R5 | The tier policy | P3 | planned (thresholds wait on probe P2, P5) |
| R6 | The per-place state machine and the drawing signal | P3, P4 | planned (signal waits on probe) |
| R7 | Recovery | P3 | planned (waits on probe P7, P8) |
| R8 | Logging | P3, P4 | planned |
| R9 | What each surface stops doing | P5, P6 | planned |
| R10 | Replay tests for every case logged this week | P3 | planned |
| R11 | The live probe, DEBUG only | P1 | built (see Probe) |
| R2.7 | The first ask is the `userid`; a tier change waits 4 s | fix | built |
| R5.2 | The size tier in backing pixels, never asked above it | fix | built (pixels or points still waits on P2) |
| R6.2, R6.3 | The drawing check for view windows, and its presumed fallback | fix | built |
| R7.6 | Code 7 is asked again after 2 s, never on a drawing element | fix | built |
| R8.6 | Time to the first drawing, logged and summarised | fix | built |
| R5.5 | Gallery page and tier from the free shared units (owner, 2026-11-30) | fix | built |
| R5.6 to R5.9 | Focus order: the window in front gets the budget first (owner, 2026-11-30) | fix | built (needs a live meeting) |
| R12 | Warm elements for closed windows | fix | built |
| R13 | Empty Multi-speaker places | fix | built |

**R1. One owner.** ([ADR 0005](../adr/0005-one-owner-for-video-subscriptions.md))
- R1.1 Only `VideoSubscriptions` and its driver call `createNormalVideoElement`,
  `cleanVideoElement`, `userid`, `setResolution`, `resize`, `subscribeVideo` or
  `showVideo`. A source scan test fails on any other file that does
  (`SourceScanTests`), shares excepted.
- R1.2 A surface calls `show`, `release`, `releaseAll` and reads `state(of:)`.
  Calling `show` again with the same arguments makes no SDK call.
- R1.3 Each place has at most one element. The element's view is added to the host
  by the owner and removed from it on release (no frozen last frame).
- R1.4 The core takes `now` from its caller; it holds no timers and no SDK types.

**R2. One request per element.** (E2.3, E2.4, E3.2, E3.3, E3.6)
- R2.1 A request is any of: setting `userid`, `setResolution`, `subscribeVideo`
  (either way), `cleanVideoElement`, and a `resize` that crosses a tier threshold
  (R5.2). Each one is a command the log names.
- R2.2 Making an element for a remote user is, in this order: create at the host's
  current size, put its view in the host (the window is visible), then ONE
  subscription. Which one waits on probe P6:
  - if `setResolution` before `userid` returns 0 and draws (P6 "small-720p-first"),
    the order is `setResolution(tier)`, then `userid`;
  - if not, the tier is never set; the host's size makes the SDK choose it (R5.2),
    and `userid` is the only request.
- R2.3 `subscribeVideo(YES)` is never called on an element whose data type is not
  None (E3.2: 88 of 88 refused).
- R2.4 `setResolution` is never called after `userid` except as a deliberate tier
  change (R5.4).
- R2.5 The owner's own video gets no `setResolution` (39 of 39 first calls fail,
  E3.6; own video is free, E2.1).
- R2.6 (2026-12-23, replaces "the same element with a new `userid`") A new person in the same place gets an
  element of their own, at most once every 2 s per place. Owner's report: the name of who speaks changes and the
  picture does not. An element given a new `userid` reports video at once whether or not it draws the new person:
  on 2026-12-21 16:20:40Z the one switch watched by the pixel check was never seen drawing in 6 s, where fresh
  elements are seen in 1 to 2 s. In a view window the last person's element is parked warm (R12), so going back to
  them asks nothing; one that would leave the new person short of room is released first. The Meeting window's
  stage releases its element and makes a new one.
- R2.7 (2026-11-29, E3.12; replaces R2.2's open question for elements whose data
  type is not None when on screen) An element's first request is the `userid`,
  set when it is made: the view's size picks the tier (R5.2). Once the view is in
  a visible window the place gets a plan (`VideoFirstAsk.plan`):
  - the size tier is at or below the place's tier (R5.3): nothing more is ever
    asked (`sizeOnly`). The Active speaker at 333 pt (666 px, 360p) and the
    Multi-speaker place at 252 pt (504 px, 360p) are this case;
  - the size tier is above it (the budget wants less, or the view is 850 px or
    taller, 1080p, R5.1): one setResolution down to the place's tier, no earlier
    than `lowerAfter` = 4 s after the `userid` (`lower`). Until then the element
    draws at its size tier.
  - Own video: `sizeOnly`, never a setResolution (R2.5).
  The explicit path (data type None on screen: setResolution, then
  `subscribeVideo`) is unchanged (R2.3). Gallery tiles wish 180p from 180 px tall
  (`VideoBudget.galleryTier(tileHeightPixels:)`), so a 154 pt tile on a Retina
  screen is `sizeOnly`. Applies to the view windows, the Meeting window's stage and
  its tiles. Tests: `VideoSubscriptionRulesTests`, `VideoFirstAskReplayTests`.

**R3. App-wide pacing.** (E2.4, E3.4, E3.10)
- R3.1 One queue for every request in the app. A request waits until 0.5 s after
  the previous one, app-wide. (The logs show no refusal that timing explains, so
  this is a guard, not the fix. Probe P1 sets it; 30 ms per user in E2.4 is a
  floor.)
- R3.2 Two requests on the same element are at least 2 s apart, a release and the
  next make in the same place at least 1.5 s apart (kept). Probe P1 and P8 set
  these.
- R3.3 Releases jump the queue: a release is never held behind a make.
- R3.4 A request held by the queue is logged once with how long it waits.

**R4. One person in several places.** (E2.5, E3.8)
- R4.1 Allowed. Each place gets its own element; each counts against the budget.
- R4.2 At most one place per person gets a tier above 360p: the largest host. The
  others get at most 360p.
- R4.3 If probe P4 shows a second element stops the first drawing ("steal"), the
  rule becomes: one element per person, and the smaller places show the person's
  name and avatar instead. Decided after the probe.

**R5. The tier policy.** (E2.1, E2.2, E2.3, E3.3)
- R5.1 Budget, app-wide, own video free: at most 2 places at 720p; never 1080p;
  the smaller tiers share 34 units with 360p = 8, 180p = 2, 90p = 1. Priority
  order as `VideoBudget` today (Active speaker and spotlight first, self view last)
  within one window; between windows the focus order of R5.6 comes first.
  A place already holding a tier keeps it, within its own window (R5.7): a focus
  change may lower the windows behind it, which is its point.
- R5.2 The size tier of a host, from its height in backing pixels: 850 px or more
  1080p (a level only, never kept, R5.1), 720 px or more
  720p, 360 or more 360p, 180 or more 180p, else 90p (E2.2; points or pixels waits
  on probe P2; `VideoSizeLevel`). A place is never given a tier above its size tier ("a bigger
  resolution may cause subscribing fail", E2.3). So a 333 pt Active speaker view on
  a Retina screen gets 360p, not the 720p that was refused six times.
- R5.3 A place's tier is the lower of its size tier, its wish (the surface's `tier`
  argument) and what the budget has left.
- R5.4 A tier change on a live, drawing element (a resize, a budget change) is one
  `setResolution`, no more than once every 4 s per place, and only downward while
  the element is not yet drawing. Probe P3 "live-change" decides whether an upward
  change on a drawing element is safe; until then an upward change is a fresh
  element.

- R5.5 The Gallery's page and tier (owner decision, 2026-11-30: on a big monitor
  show as many people as fit, up to the budget, not name-only tiles). The
  shared units left for 360p, 180p and 90p are `34 - 8 x (360p held) - 2 x (180p
  held) - (90p held)`, never below 0; 720p places cost none (`VideoBudget.smallUnitsFree`).
  The Gallery page is the largest step of 1, 2, 4, 6, 9, 12, 16, 20, 25, 30, 34 that
  the grid holds (meeting-window-layout R2a) and whose tier fits: the tile's size
  tier (R5.2) at 2 units each, or 90p at 1 unit each when 180p would not fit. So
  a page of up to 16 draws 180p, up to 34 draws 90p. Everything above it in the
  R5.1 order (and warm elements, R12.4) spends first; the Gallery takes what is
  left. Both Gallery surfaces use `GalleryPage.choose`; a short last page keeps
  180p when it fits. Replaces the old cap of 16 (free 180p streams) and 12.
  R5.5.1 The Meeting window's Gallery counts only what the view windows hold
  live, not warm elements: warm elements yield to its page and are released
  when the page needs their units (`meetingGalleryFreeUnits`,
  `yieldWarmForMeetingGallery`). Otherwise its page grew a minute after a view
  window closed, reshuffling faces. The subscribe path itself is unchanged: only
  the tier asked for (90p instead of 180p on a full page) differs, through the
  same paced first ask (R2.7, R3).

- R5.6 Focus order (owner decision, 2026-11-30, option A: "the window you're
  looking at gets the video budget first; windows behind drop to small or paused
  video"). View windows are ranked `front` (the key window, else the frontmost on
  screen), `visible` (the rest with something showing, front to back by z-order),
  `behind` (minimised, not on this desktop, or under 5% uncovered by other
  windows; ordered by the old R5.1 view order). `FocusRules.order`.
- R5.7 Windows are served in that order, one after another (`FocusBudget`): each
  at the tiers it wants (own priority order inside it), the Gallery's page chosen
  by `GalleryPage.choose` from the shared units left at its turn (R5.5). So a
  full-screen Gallery in front gets up to 34 tiles whatever Active speaker and
  Multi-speaker behind it held. Seen first in the class simulator: Gallery behind
  Multi-speaker (3 x 360p) got 9 tiles.
- R5.8 A window that is `behind` asks for 90p only (a held 720p place stays: 720p
  costs none of the 34 shared units, and it comes back with no new request); when
  the units are gone it gets no stream. A place without a stream shows the name
  card with "Paused while another window is in front" (no last frame kept: the
  element is released). The Meeting window's elements are `external` usage and
  count first, whichever window is in front.
- R5.9 No thrash: a new order is used once it has held 1 s (`FocusDebounce`; the
  tick is 1 s, so a mouse pass is ignored); a window opening or closing re-plans
  at once. Each change is the existing path: one tier change per element, R3
  queue and spacing, R5.4. When focus returns, the window asks for its tiers
  again, through the warm pool where it holds the element (R12.2).

**R6. The per-place state machine.** (E3.5, E3.7, E3.11)
- R6.1 States: `idle`, `requested`, `drawing`, `cameraOff`, `refused`, `waiting`,
  `retrying`, `fresh`, `givenUp`. Each transition is one log line with its cause.

  | From | Event | To |
  | --- | --- | --- |
  | idle | `show` | requested (element made, R2.2) |
  | requested | the drawing check passes | drawing |
  | requested | data type Avatar | cameraOff |
  | requested | refusal (any code) | refused |
  | requested | 4 s with no pass (still or dark pixels) | refused (reason "dark") |
  | drawing | refusal, or a check fails after an event | refused |
  | drawing, cameraOff | data type Avatar / Video | cameraOff / requested |
  | cameraOff | data type Video, element made at avatar | fresh (R7.3) |
  | refused | at once | waiting (W seconds, R7.1) |
  | waiting | W over, no retry used, the refused request was `setResolution` | retrying |
  | waiting | W over, otherwise | fresh |
  | retrying | the drawing check passes / fails | drawing / fresh |
  | fresh | old element released, 1.5 s later a new one made | requested |
  | fresh | 3 fresh elements this run | givenUp |
  | givenUp | camera status On, a new person, a size-tier change, or 60 s | fresh (a new run) |
  | any | `release` | idle (element released) |

- R6.2 The drawing signal is the pixels of our own window where the host sits:
  an 8x8 luminance sample read with a ScreenCaptureKit screenshot of that window,
  taken every second while a place is `requested` or `retrying` (at most 6
  samples), and again once after any event on a `drawing` place. Drawing means two
  samples a second apart differ by more than 1.5 per cell on average
  (`ProbeDrawJudge`, tested). The SDK gives no frame event (E1.5, E2.6), the data
  type follows the camera (E3.5) and the layer tree grows before any frame (E3.11),
  so none of those can say "drawing". This choice waits on the probe: every probe
  observe logs this verdict beside what the owner saw.
- R6.3 If the probe shows the pixel check cannot see SDK video (a Metal layer
  missing from the screenshot) or costs too much, the fallback is "presumed
  drawing": data type Video and no refusal for 3 s, logged as `presumed`, never as
  `drawing`.
- R6.5 (2026-11-29, built for the view windows only) The check of R6.2 runs once a
  second from the view windows' tick while an element's data type is Video and it
  is not known to draw, at most `VideoDrawWatch.maxSamples` = 10 samples per run.
  Only our own window is read, and only when screen recording is already allowed
  (`CGPreflightScreenCaptureAccess`, which never asks). Drawing means movement
  between two lit samples (a dark place turning into an avatar is not video). A
  refusal starts a new run. Without the pixels, R6.3's presumed is logged.
  `ZoomMeetingSDKClient+VideoDraw.swift`, `VideoDrawWatch`.
- R6.4 A place that is `requested` or `retrying` shows "Waiting for video"; `cameraOff`
  shows the name and avatar; `givenUp` shows "Video could not start". No surface
  decides these on its own.

**R7. Recovery.** (E3.5, E3.7, T2)
- R7.1 A refused or dark place waits W = 8 s (kept from ea7f2c9 until probe P8
  gives the shortest wait that works), longer under a run of refusals (2, 4, 8, 16,
  32 s, the existing backoff; never shorter than W). Since 2026-11-29 W is for
  real refusals and for a code 7 after its quick retries are used (R7.6).
- R7.2 One retry on the same element, and only when the refused request was a
  `setResolution`: it is asked again at the place's tier, which R5.2 has by then
  lowered to the size tier. Any other refusal goes straight to a fresh element.
- R7.3 An element made while the person's camera was off (data type Avatar when
  made) is replaced by a fresh one when the video starts, once (E3.7; probe P7
  confirms or drops it).
- R7.4 At most 3 fresh elements per run, then `givenUp`. A run ends with drawing or
  with `release`.
- R7.5 Never a second `subscribeVideo(YES)` on a live element (R2.3), never a
  rebuild of a drawing place, never a retry inside W.
- R7.6 (2026-11-29, E3.12; amends R7.1 and R7.5 for code 7) Code 7 means "slow
  down", not "no". After a code 7 the place waits `quickRetryWait` = 2 s (R3.2's
  per-element spacing), not W, at most `maxQuickRetries` = 3 times in a row; then
  the patient path (W = 8 s, R7.1). Real refusals (any other code) wait W as
  before. What is asked again depends on what was refused (the element's last
  request, `ElementWatch.refusedRequest`): only a refused setResolution takes the
  quick path, asked again on the same element. A refused `userid` or subscribe
  waits W and then gets a fresh element (R7.2), because the stage and the tiles
  have no drawing check and a drawing place is never rebuilt (R7.5); it happened
  once since 344e42b (T2 #90). An element
  the pixel check sees drawing (R6.5) is never retried or rebuilt, and its refused
  tier change is not asked again; the refusal is forgotten and logged. Each
  refusal line names `refused=` and `sinceRequest=`.

**R8. Logging.** One prefix, `Video:`, in `Greenroom-video.log`, key=value pairs.
- R8.1 Every request: `Video: request place=view/activeSpeaker/stage el=7e2880
  user=33556480 req=setResolution tier=360p rc=0 viewPx=740x666 sinceElement=0.00s
  sinceAny=0.52s held=0.31s`.
- R8.2 Every state change: `Video: state place=... el=... requested -> refused
  cause=refusal code=7 sinceRequest=0.21s`.
- R8.3 Every drawing check: `Video: check place=... samples=3 moved=4.12 verdict=drawing`.
- R8.4 Every 30 s while any place is live: one summary line with each place, its
  state and tier, and the budget in use.
- R8.5 The log keeps working with `refusals.py`'s successor: the replay fixtures
  of the next week are cut from these lines.
- R8.6 (2026-11-29, built for the view windows) Time to video. Each view-window
  element logs once `first drawing key=... after=1.84s via=pixels reused=false
  requests=1 refusals=0 tier=360p viewPx=...`, the seconds from made (or taken
  back warm) to the first drawing verdict; `presumed video ... via=dataType` for
  the fallback; `no drawing seen` when a run of samples ends without one. Each plan
  logs `plan=sizeOnly(...)` or `plan=lower(...)` with `viewPx` and `sinceUser`.
  `scripts/video-first-drawing.py [log] [--since ...]` summarises them per window
  kind (median, p90, max) and, for logs from before, estimates the time to the
  last request Zoom did not refuse.

**R9. What each surface stops doing.** Each change deletes code; nothing is moved
beside it.
- R9.1 Meeting window stage (`stageView`, `makeStageElement`, `retireStage`,
  `stageWatch`, `stageBackoff`, `stageRebuilds`, `stageGaveUp`, `nextStageSwitchAt`):
  becomes `video.show(.stage, user:, in:, tier: .p720)`.
- R9.2 Meeting window tiles (`participantView`, `makeTile`, `retireTile`,
  `tileWatch`, `tileBackoff`, `tileRebuilds`, `tileGaveUp`, `resolution(for:)`,
  `pruneParticipantViews`): `video.show(.tile(id), ...)` and `release`.
- R9.3 View windows (`ViewVideoStore`, `viewVideoView`, `makeViewElement`,
  `subscribeIfReady`, `backOff`, `noteViewVideoFailure`, `noteViewVideoDataType`,
  `viewVideoWaiting`): `video.show(.view(view, slot), ...)`; the black-window
  fallback reads `state(of:)`.
- R9.4 Rail self view and the self view window (`makeRailSelfView`): `video.show(.railSelf / .selfView, user: me, ...)`.
- R9.5 Deleted with them: `paceSubscribe`, `subscribeThrottle`, `otherHolders`
  (the owner knows every holder), `ElementWatch`, `ElementRecovery`,
  `VideoArrival`, `SubscribeBackoff` (its timing moves into `VideoPlan`),
  `meetingWindowVideoUsage` and `VideoBudget`'s external usage (one budget, one
  owner). Their tests are replaced by `VideoPlan` tests that cite R numbers.
- R9.6 The container delegate keeps only the routing to the driver (and the
  probe's, in DEBUG).

**R10. Replay tests.** Each logged case this week is a fixture, cut from
`Greenroom-video.log` into `docs/specs/video-subscriptions/fixtures/` (audio events,
speaker picks and screen names left out). A replay test feeds the fixture's surface
wants (which place asked for whom, at which size, when) into `VideoPlan` through
`ReplayVideoDriver`, which answers each request the way the fixture shows Zoom did
(return codes, refusals with their timing, data types). Where the new plan makes a
request the fixture never shows, the driver answers with the rule the evidence
supports (E4) and the test says so. The rebuild must pass all of these:

| Test | Fixture | What happened | What the rebuild must do |
| --- | --- | --- | --- |
| RT1 | RT01 2026-11-23 06:19:31 to 55 | stage: explicit subscribe on Video/Avatar, refused, 4 fresh elements in 20 s, all refused | no `subscribeVideo(YES)` at all (R2.3); one request; no fresh element without a refusal |
| RT2 | RT02 2026-11-23 07:07:11 to 22 | Active speaker 720p: explicit subscribe after `userid`, refused, kept as "showing" | one request; the 376x252 view gets at most 360p (R5.2); "showing" only by the drawing check |
| RT3 | RT03 2026-11-23 07:07:24 to 53 | stage: the same, kept as "showing" | as RT1 |
| RT4 | RT04 2026-11-23 04:13:21 to 04:15:21 | self view: `setResolution` returned 1, asked again | no `setResolution` for own video (R2.5); no retry |
| RT5 | RT05 2026-11-25 10:14:25 to 47 | stage made at avatar, `setResolution` 1, video 2 s later | `cameraOff`, then a fresh element when video starts (R7.3) |
| RT6 | RT06 2026-11-25 10:14:52 to 10:17:12 | Active speaker (497x333, 720p) and a new stage element for the same person in one second: both refused | the two makes are 0.5 s apart (R3.1); the view gets 360p (R5.2); only the stage may hold 720p (R4.2) |
| RT7 | RT07 2026-11-25 10:19:23 to 10:21:53 | stage asked while the view held the same person: accepted | allowed (R4.1); the stage keeps 720p, the view 360p |
| RT8 | RT08 2026-11-25 20:17:53 to 20:20:36 | stage made 3 s after admission, at avatar; video 1 s later; blank for minutes (owner) | `cameraOff` then fresh (R7.3); the place never reads "drawing" without a passing check |
| RT9 | RT09 2026-11-25 20:20:38 to 44 | Active speaker 505x473 at 720p: drew (owner) | one request, `drawing` after the check; on a 2x screen 720p is allowed (946 px) |
| RT10 | RT10 2026-11-25 20:21:11 to 56 | Meeting window hidden and shown: stage released and made again 3 s apart, drew (owner) | release and make 1.5 s or more apart (R3.2); one request each |
| RT11 | RT11 2026-11-25 20:22:04 to 59 | Active speaker opened and closed 3 times, 1 to 3 s apart: no refusal, drew | the same requests, no extra; nothing held longer than R3.2 needs |
| RT12 | RT12 2026-11-26 02:14:02 to 13 | Active speaker made at avatar 8 s after the person waited; video 2 s later; fresh element | `cameraOff`, then one fresh element (R7.3) |
| RT13 | RT13 2026-11-26 02:14:13 to 44 | the fresh element: `setResolution(720p)` on 370x333, refused, kept, dark (owner) | 360p at most (R5.2) and set before `userid` or not at all (R2.2); a refusal leads to `waiting` then a retry, never "kept" |
| RT14 | RT14 2026-11-26 02:14:44 to 56 | closed and opened twice, 1 s apart, each refused the same way, dark | as RT13; the release-to-make gap is 1.5 s (R3.2) |
| RT15 | RT15 2026-11-26 02:14:57 to 02:15:10 | stage made while the dark view held the person: drew (owner) | allowed (R4.1); the stage `drawing`, the view not |
| RT16 | RT16 2026-11-26 02:15:11 to 02:27:42 | reopened, refused again, dark for 12 minutes | as RT13; after W, a retry at 360p, then fresh, then `givenUp` with "Video could not start" shown, never 12 minutes of a dark tile reading fine |
| RT17 | RT17 2026-11-25 12:37:25 to 46 | Active speaker opened and closed 15 times in 21 s with no one else in the meeting | no element made for nobody |
| RT18 | RT18 2026-11-25 12:37:53 to 12:38:40 | self view opened and closed 5 times, 1 to 15 s apart | one `userid` per open, no `setResolution`, every release cleans |

After the live probe, its own log becomes fixtures too (one per scenario case).

**R12. Warm elements.** (2026-11-29; built for the view windows) Opening the same
window again, or another showing the same person, should not ask Zoom again.
`WarmVideoPool` (pure, `VideoSubscriptionRules.swift`), held by `ViewVideoStore`.
- R12.1 When a window closes or hides, or a place leaves its window (a Gallery
  page turn, a Multi-speaker place emptied), an element that was showing video
  (drawing, or presumed) and is not refused or given up is parked: its view leaves
  every window, it stays subscribed, nothing is asked. Anything else is released
  as before. A warm element that Zoom refuses is released.
- R12.2 A place for the same person whose plan would hold exactly the warm
  element's tier takes it back with no request (the size and the budget must give
  the same tier: a different tier would be a setResolution on a drawing element,
  and upward ones wait on probe P3, R5.4). Logged `reused warm`.
- R12.3 Released after `WarmVideo.keepFor` = 60 s, when the person leaves the
  meeting, at the meeting's end, and beyond `WarmVideo.maxEntries` = 6 (the oldest
  first).
- R12.4 Warm elements count against the R5 budget at the tier they hold, below
  every live place: when a live place (a view window's, or the Meeting window's
  stage) would get less than it would with no warm elements, the oldest warm ones
  are released until it does not. They are not lowered to a smaller tier while
  warm: that would be a request on close and a refused-or-new element on reopen.
- R12.5 Moving an element into another window is not proven to keep it drawing
  (the Meeting window does it on a form change, never checked). A reused element
  that a whole run of samples (R6.5) never sees drawing is replaced by a fresh one.
- Tests: `WarmVideoPoolTests`, `VideoSubscriptionRulesTests.testReusedElementThatNeverDrawsIsReplaced`.

**R13. Empty Multi-speaker places.** (2026-11-29; owner report: one tile with
video, the other blank) When fewer people have spoken than the window has places,
the empty places keep their place and show "Waiting for someone to speak" in the
window's quiet line style (13 pt medium, `MeetingTheme.secondaryTextNS`).
Chosen over using only the filled places: the layout never moves when someone
speaks, so no place is resized across a size tier (a request, R2.1) and no
picture jumps. `MultiSpeakerEmptyPlaces`, `MeetingViewRulesTests`.

## Probe

**R11. The live probe.** The questions E4 leaves open are settled with the real
SDK in a real meeting, before the rebuild. Code: `App/Zoom/VideoProbeScript.swift`
(the scenarios), `App/Zoom/VideoProbeRunner.swift` (the sequencing and the drawing
judge), `App/Zoom/VideoProbe.swift` (the SDK side and its window). All three are
inside `#if DEBUG`. Tests: `Tests/VideoProbeTests.swift`.

- PR1 The script (`VideoProbeScript.scenarios`):
  - PR1.1 The whole run is estimated at 10 to 15 minutes (12 today; asks counted
    as 30 s each).
  - PR1.2 Every scenario releases every element it makes and never uses one it has
    not made.
  - PR1.3 The scenarios are P0 to P9 (table below), with the gaps 8, 4, 2, 1 and
    0.5 s and the waits 1, 4, 8 and 16 s, and the tiers 180p, 360p and 720p.
  - PR1.4 The camera scenario (P7) asks the owner at least twice.
  - PR1.5 Every slot fits the window's 1220x590 pt video area, side by side, never
    overlapping.
- PR2 The runner (`VideoProbeRunner`):
  - PR2.1 Start runs every step up to the first wait, observe or ask; a wait is
    measured from the moment it began, so half-second gaps are kept.
  - PR2.2 An observe samples at once and every second, then gives one verdict.
  - PR2.3 An ask pauses until the owner presses Done.
  - PR2.4 Skip releases every element and starts the next scenario after 5 quiet
    seconds (or finishes, after the last).
  - PR2.5 Stop releases every element; nothing runs after it.
  - PR2.6 Every log label names the scenario and the case ("P2.h333").
- PR3 The drawing signal (`ProbeDrawJudge`): `dark` when every sample is flat and
  dark, `drawing` when two samples differ by more than 1.5 per cell, `still` when
  there is texture that never changes (an avatar, a name, a frozen frame),
  `unknown` under two samples.
- PR4 Every line starts `VideoProbe t=+<seconds>` and names the case, the slot and
  the element: each SDK call with its return code and the gaps since the element's
  last request and since any request; each container callback (refusal with the
  time since the element's last request, data type, user change) and the other
  person's video status and quality; each sample (data type, `getUserVideoSize`,
  the layer probe, the pixel mean, spread and movement); one VERDICT per slot per
  observe; the view's size in points and pixels, the screen's scale and name.
- PR5 The probe compiles only in Debug: a Release build has no "VideoProbe"
  string. Checked 2026-11-26: the Release binary has 0, the Debug one 11.
- PR6 It makes its own elements and leaves the stage, tiles and view windows
  alone; the container delegate hands its elements to it first. The owner closes
  every other video surface before it starts (P0).

| Scenario | What it does | Question it answers |
| --- | --- | --- |
| P0 Get ready | asks the owner to close the views and use the Bar; logs the meeting | baseline: what else holds video |
| P1 Open and close quickly | one 592x333 element made, watched 3 s, released, three times at each gap 8, 4, 2, 1, 0.5 s | how fast a place may be closed and opened (R3.1, R3.2) |
| P2 720p on small and large views | `setResolution(720p)` 1.5 s after `userid`, on views 180, 270, 333, 405, 473, 560 pt tall; then 360p at 333 | is the size threshold real, in points or pixels (E3.3, R5.2) |
| P3 Tiers, changes and resizes | 180p and 1080p on the small view; 360p, 720p, 180p, 720p on one live element; a resize up and down | how a tier change and a resize count (R5.4) |
| P4 One person in two places | a second element later, both at once, and at 720p plus 360p | allowed, stolen, or refused (R4) |
| P5 Four elements at 720p | four 290x480 elements of the same person at 720p, then four at 360p | the quota codes 3 to 6 (R5.1) |
| P6 Resolution before the user | `setResolution` before `userid`: 720p and 360p small, 360p large | the request order (R2.2) |
| P7 Camera off, then on | made while the camera is off, then on; a fresh element while it flows; off and on again | the 20:18Z blank (R7.3) |
| P8 Asking again after a refusal | a refusal provoked as in E3.3, then the same request after 1, 4, 8, 16 s; 360p after 4 s; a fresh element | the wait W and the retry (R7.1, R7.2) |
| P9 A second subscribe on a live element | explicit `subscribeVideo(YES)` on a live element, NO, YES | E3.2 again, and whether NO then YES recovers |

### How to run the probe (for the owner)

You need: a Debug build of Greenroom from this branch, your Mac, and a phone
signed in to Zoom (any account) with its camera on. About 15 minutes, and someone
to hold the phone or a stand for it. Nothing here is recorded or sent anywhere
except the log file.

1. Start a meeting in the Debug build, the way you always do.
2. Join the same meeting on the phone. Admit it from the waiting room. Turn its
   camera on. Point it at something that moves a little (a face, a hand), not a
   blank wall: the probe reads whether the picture changes.
3. Close every meeting view window (Active speaker, Self view and so on) and
   shrink the meeting to the Bar.
4. Click any Greenroom window, then choose Debug > Video Probe… in the menu bar.
   The probe window opens. It says who the other person is.
5. Press Start. The window shows the scenario, the time left, and black boxes
   where it puts video. Leave it on screen and do not move or cover it: it reads
   its own pixels.
6. When a grey box asks for something ("Ask the other person to turn their camera
   OFF"), say it to the phone's holder, wait until it is done, then press Done.
   It asks once at the start (P0) and three times in scenario 8 (P7).
7. Skip moves on to the next scenario if one hangs. Stop ends the run; closing the
   window stops it too.
8. When it says Finished, end the meeting. Tell me "probe done". Every result is in
   `~/Library/Logs/Greenroom-video.log`, on the lines starting `VideoProbe`.
9. While it runs, note anything you see that the log cannot: a box that stays
   black, a frozen picture, the phone's own screen saying something.

If something goes wrong, press Stop, then close the window. The meeting itself is
not touched by the probe.

## Status, 2026-11-29

Built and tested (CHECK OK), not yet seen in a meeting:

| Rule | Where | Needs a live meeting to confirm |
| --- | --- | --- |
| R2.7 first ask | `VideoFirstAsk`, `paceSubscribe`/`paceLowering` (view windows, stage, tiles) | that a `sizeOnly` element draws at once (as the 473 pt cases did); that a `lower` setResolution 4 s after the `userid` is accepted; that a 1080p-sized view for 4 s does not refuse another 720p place |
| R7.6 quick retry | `ElementWatch.noteRefusal`, `ElementRecovery.decide` | that a code 7 asked again 2 s later is accepted (the logs show only 8 s) |
| R6.5, R8.6 drawing check, time to video | `ZoomMeetingSDKClient+VideoDraw.swift`, `VideoDrawWatch` | that the window screenshot sees the SDK's Metal layer (R6.3); run `scripts/video-first-drawing.py --since <meeting>` after it |
| R12 warm elements | `WarmVideoPool`, `parkViewVideo`, `takeWarmViewElement` | that an element moved to another window keeps drawing (R12.5 replaces it if not) |
| R13 empty places | `MultiSpeakerEmptyPlaces`, `MeetingViewContent.layoutGhosts` | how it looks |

Expected time to video, from the log (E3.12): before, about 1 s when nothing was
refused and 8 to 10 s for the half that were; after, about 1 s for both, since
the refused request is not made in the first seconds and a refusal costs 2 s, not
8. Not covered: the Meeting window's stage and tiles get R2.7 and R7.6 but no
drawing check or time-to-video line; the full owner (R1, R9) is still a plan.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | R11: the probe, DEBUG only | built | the probe commit on `video-subscriptions` |
| P2 | The live probe run; E4's open rows answered; R2.2, R3, R4.3, R5.2, R5.4, R6.2, R7 numbers set in this spec | planned (owner) | |
| P3 | `VideoPlan` and the replay tests RT1 to RT18 (R1.4, R2 to R8, R10), test-first | planned | |
| P4 | `ZoomVideoElementDriver` and `VideoSubscriptions` (R1, R6.2, R8) | planned | |
| P5 | Surfaces move to the owner, one per commit: view windows, stage, tiles, self views (R9.1 to R9.4) | planned | |
| P6 | Old code deleted (R9.5, R9.6), the codemap and glossary updated, a live check of RT8, RT13 and RT16 with the owner | planned | |
