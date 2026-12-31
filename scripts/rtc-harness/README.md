# rtc-harness

A command-line Mac host for the Stage presenter path (docs/specs/stage-webrtc.md). It compiles the app's own
`PresenterRTC`, `PresenterPeer`, `PresenterVideoRenderer`, `StageRTCRules` and `PresentationFeed` (symlinks into `App/`),
with two small stubs in `Stubs.swift` (`QuestionsService`, `WifiCamLog`), against the live Catalyst service.
`drive.mjs` (Node 22, no packages) runs the real page https://greenroom.catalystappsail.in/present/ in headless Chrome (no window;
`getDisplayMedia` is a fake animated canvas) and checks join, ICE, the three data channels, PDF upload, slide pictures,
overlay, reconnect without re-upload, Stop presenting, stream video frames, and a forgotten code.

    ./run.sh          # VERBOSE=1 to see the Mac's events; creates and closes its own questions session
