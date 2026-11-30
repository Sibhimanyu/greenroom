# Crash reports: offer to report a crash through Heresay, with what is needed to fix it

Terms: `GLOSSARY.md`. Code: `App/CrashReport/` (pure rules: `LogSeverityRules`, `LogRedaction`, `CrashIPS`, `CrashReportRules`; the carrier `CrashReportCenter`, the log mirror `AppLog`), `App/UI/CrashReportSheet.swift` (the prompt). Tests: `Tests/LogSeverityRulesTests.swift`, `LogRedactionTests.swift`, `CrashIPSTests.swift`, `CrashReportRulesTests.swift`. Related: Heresay Swift package (`Heresay.send`, `HeresayNudge`).

## Problem

Heresay's `.crash` nudge offers a report after a bad ending, but the report carries only the trail and the OSLog errors. Greenroom logs almost everything to its own files (`Greenroom-session.log`, `Greenroom-video.log`, `Greenroom-menubar.log`), so none of it reached Heresay, and a crash report arrived with nothing to fix it from.

## Goal

After a crash, the next launch asks once, in Greenroom's own words, and the report that goes carries the version, the run, what was live, how it crashed and the last of the logs, with people taken out. The person sees all of it and always decides.

## Non-goals

- Sending without asking (`HeresayCrashReports.send` stays off).
- Anything about hangs that are not exits, or quits Greenroom did itself.
- Symbolicating frames on the device.

## Requirements

### R1. The logs reach Heresay's black box
Every line written to the session, video and menu bar logs is also written to `os.Logger` (subsystem is the bundle id, category `session`, `video` or `menubar`). `LogSeverityRules.severity(of:)` decides the level: lines that say something failed (fail, error, refused, couldn't, could not, warning, timed out, timeout, crash, denied, giving up, did not, exception, abort and the like) go in at `.error`; everything else at `.info`. Phrases that carry a marker and mean the opposite (`ZoomSDKError_Success`, "No frames were dropped", the status line's "(error 101, end reason 0)") do not count. The text is redacted (R3) before it is written.
Acceptance: real lines of each kind map as above; a success code is not an error; a redacted line is what the logger gets.
Status: built.

### R2. Unclean exit and the crash report
A marker file (`~/Library/Application Support/Greenroom/run-marker.json`) is written at launch, touched every 60 s and deleted in `applicationWillTerminate`. At the next launch a marker still on disk, from another process that is no longer running, is an unfinished run. It is kept as the pending crash until answered or 14 days old; a newer one replaces an older. The newest `~/Library/Logs/DiagnosticReports/Greenroom-*.ips` for that run (its process id, else captured after it began and before this launch) is read for the exception type, signal, termination, abort message, crashed thread name, its top 15 frames and, if present, the top 10 frames of where an Objective-C exception was thrown, and the app's build id. The file may be absent.
Acceptance: marker rules (this pid, a live pid, none, expiry, replacement, answered); a synthetic `.ips` of the real shape parses; the pick prefers the run's pid and ignores reports from before the run or after this launch; a missing file gives a summary without a crash section.
Status: built.

### R3. Privacy: names out before anything leaves
`LogRedaction.redact(_:)` takes out, from every log line in the report and every line mirrored to `os.Logger`: text in curly quotes (topics, window titles, layout and file names), participant names in the app's sentences ("X is waiting to join", "Sent X back to the waiting room", "request from X user=", "Spotlight student: X"), emails, links with a scheme (join links), `passcode`/`pwd`/`password`/`zak`/`token`/`secret` values, bearer and JWT tokens, any 32-character opaque string, nine-to-eleven digit meeting numbers, the Mac user's name in a path and the session folder's name. The time at the start of the line stays. It is a pattern rule, so the sheet says what is removed and shows the text before Send (R5).
Acceptance: a sample line of each kind comes out without the private part and with the rest of the sentence; a line with nothing private is unchanged.
Status: built.

### R4. The summary
`CrashSummary.build` makes the text: version and build, macOS, when the run began, when it ended (the crash time, or "last seen running" with a note that no macOS report was found), the run's length, whether a meeting was live and whether a recording was in progress (both read from the session log's own words), the take file name when a recording was live (not its folder) and that the file is written in short pieces and was left as it is (plus the line the launch-time take recovery, `crash-safe-recording` R11, wrote about it), the crash section (R2), the last 150 session log lines and 80 video log lines of that run, cut at the end of the run. Each line is redacted and shortened to 240 characters. The whole is at most 20,000 characters (oldest log lines go first); the compact form, used when the server refuses the full one, is at most 4,000.
Acceptance: each section is present or absent as its input says; logs from before the run and after its end are left out; the limits hold.
Status: built.

### R5. The prompt
On a launch with a pending crash, once the main window is up, not during onboarding and not while a meeting or take is live, a sheet over the main window says "Greenroom closed unexpectedly last time. Send a report so it can be fixed?", lists what is included and what is removed, has "Show what's included" (the summary, scrollable and selectable), Send and Not now. It is offered at most once per launch, and re-checked every 20 s until it can show. Send is amber (it leaves this Mac). Send calls `Heresay.send(.broken, text:)` with the summary (Heresay's `present(text:)` keeps 2,000 characters, too few); on a refusal it tries once with the compact form; a failure is said in the sheet and the person can try again or press Not now. Nothing is sent before Send. Sent or Not now marks that crash answered, and it is never asked about again.
Acceptance: `CrashPromptRules.shouldAsk` is true only when a crash is pending, the main window is up, onboarding is not showing, nothing is live and it has not asked this launch.
Status: built.

### R6. One prompt, not two
`Heresay.configure` no longer includes `.crash` in `nudge:` (clicks, circles and stalled stay), so Heresay's own "app crashed" note does not appear beside Greenroom's.
Acceptance: the nudge set in `GreenroomApp.init` has no `.crash`.
Status: built.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | see git log |
| P2 | Failing tests, then R1 to R4 pure rules | built | see git log |
| P3 | The mirror, the marker, the carrier and the sheet (R1, R2, R5, R6) | built | see git log |

Not verified live: a real crash, the relaunch, the sheet over the real window, and Send reaching Heresay (and the server accepting up to 20,000 characters). The sheet is checked off screen (`scripts/render/crash-report.sh`).
