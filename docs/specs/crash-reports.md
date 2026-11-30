# Crash reports: Heresay's own prompt, with Greenroom's logs in it

Terms: `GLOSSARY.md`. Code: `App/CrashReport/` (pure rules `LogSeverityRules`, `LogRedaction`; the log mirror `AppLog`). Tests: `Tests/LogSeverityRulesTests.swift`, `Tests/LogRedactionTests.swift`. Related: the Heresay Swift package (`HeresayNudge.crash`, its black box).

## Problem

Heresay's `.crash` nudge offers a report after a run that ended badly (a crash, a hang the system killed, a force quit). The report carries the trail and the app's own OSLog errors and faults (up to 30, saved as the run goes, so they outlive the crash), and MetricKit's crash when macOS hands it over. Greenroom logged almost everything to its own files (`Greenroom-session.log`, `Greenroom-video.log`, `Greenroom-menubar.log`), so none of it reached Heresay.

## Decision (owner, 2026-11-30)

Use Heresay's own crash prompt and report UI. Greenroom does not draw a prompt of its own. A first version did (a sheet with its own summary, the .ips and log tails, sent with `Heresay.send`); it was removed.

## Requirements

### R1. The logs reach Heresay's black box
Every line written to the session, video and menu bar logs is also written to `os.Logger` (subsystem is the bundle id, category `session`, `video` or `menubar`). `LogSeverityRules.severity(of:)` decides the level: lines that say something failed (fail, error, refused, couldn't, could not, warning, timed out, timeout, crash, denied, giving up, did not, exception, abort and the like) go in at `.error`; everything else at `.info`. Phrases that carry a marker and mean the opposite (`ZoomSDKError_Success`, "No frames were dropped", the status line's "(error 101, end reason 0)") do not count. The text is redacted (R2) before it is written.
Acceptance: real lines of each kind map as above; a success code is not an error; a redacted line is what the logger gets.
Status: built.

### R2. Privacy: names out before anything leaves
`LogRedaction.redact(_:)` takes out, from every line mirrored to `os.Logger`: text in curly quotes (topics, window titles, layout and file names), participant names in the app's sentences ("X is waiting to join", "Sent X back to the waiting room", "request from X user=", "Spotlight student: X"), emails, links with a scheme (join links), `passcode`/`pwd`/`password`/`zak`/`token`/`secret` values, bearer and JWT tokens, any 32-character opaque string, nine-to-eleven digit meeting numbers, the Mac user's name in a path and the session folder's name. It is a pattern rule; Heresay's form shows the person what goes before they send.
Acceptance: a sample line of each kind comes out without the private part and with the rest of the sentence; a line with nothing private is unchanged.
Status: built.

### R3. Heresay's prompt
`Heresay.configure` uses `nudge: .all` (clicks, crash, circles, stalled): after a run that ended badly Heresay offers the report in its own UI. `crashReports` stays `.off`: nothing is sent without the person.
Acceptance: the nudge set in `GreenroomApp.init` includes `.crash`.
Status: built.

Not verified live: a real crash, the relaunch, Heresay's prompt and that the report carries Greenroom's mirrored errors.
