# Video subscriptions

One owner for every remote video picture Greenroom draws: the Meeting window's
stage and tiles, the meeting view windows and the self views. Words follow
[GLOSSARY.md](../../GLOSSARY.md). Statuses follow [the spec rules](README.md#status).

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

### E4. Answers

| Question | Answer | Mark |
| --- | --- | --- |
| What code 7 means | Zoom saw a second subscription request for an element (or user) too soon. Counted: setting `userid`, `subscribeVideo`, a resolution switch, and an unsubscribe. A `setResolution` that matches the size the SDK already chose is not a switch. | documented (E1.3, E2.4), proven for explicit asks (E3.2) and for 720p on small views (E3.3); the window length is not known |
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
