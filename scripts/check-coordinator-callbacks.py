#!/usr/bin/env python3
"""R109 guard: a closure the coordinator hands to another object must say which thread it runs on.

`CoordinatorController` is `@MainActor`, but the project builds in Swift 5 mode, so the compiler lets a helper call a
coordinator closure from a worker queue and the closure then touches `@Published` state off the main thread (the second
camera's frame queue called `log:`, SwiftUI trapped in `MainActor.assumeIsolated`, 2026-12-15).

In every coordinator file (App/CoordinatorController*.swift, App/*/CoordinatorController+*.swift) this scans two shapes:
  1. `receiver.callback = { ... }`   2. `label: { ... }` passed to an initialiser or method
and, when the closure body reaches back into the coordinator (`self?.`, `self.`, `[unowned self]`, `[weak self]`), it must
be one of:
  - a hop: the body contains DispatchQueue.main, Task { @MainActor, MainActor.run or MainActor.assumeIsolated;
  - only the thread-safe `log` (R108: `self?.log(...)` hops by itself);
  - the callback name is in MAIN_ONLY below, with the reason its callee only fires it on the main thread.
A new hookup fails until its author has read the helper and either hopped or recorded why it is main-only.
Usage: check-coordinator-callbacks.py [root]   (default: App)
"""
import re, sys, pathlib

# callback name -> why it only ever fires on the main thread (the callee is @MainActor, a window/control, a main-queue
# timer or notification, or a Zoom SDK delegate, which the SDK calls on main).
MAIN_ONLY = {
    "retry": "JobCenter is @MainActor and calls a job's Controls closures only from its own methods (Try again, a network return)",
    "onConnected": "YouTubeConnectionStore is @MainActor and fires it from refresh(), on main",
    "legacyCredentials": "YouTubeConnectionStore and its token lookup are @MainActor; the provider is @MainActor too",
    "cancel": "JobCenter is @MainActor and calls a job's cancel closure only from its own cancel, on main",
    "start": "JobCenter is @MainActor and calls a job's start closure only from schedule(), on main",
    "onSelfViewPlaced": "LayoutEngine is @MainActor and fires it from placeRecordWindows, a main-thread placing pass",
    "beforeRevoke": "AccountStore is @MainActor and calls it from its own sign-out, on main",
    "roomWebAllowed": "CoHostService is @MainActor and reads it while making its snapshot, on main",
    "roomControls": "CoHostService is @MainActor and reads it while making its snapshot, on main",
    "roomPress": "CoHostService is @MainActor and calls it from its own handling of a web press",
    "roomPresenterSay": "CoHostService is @MainActor and calls it from its own handling of a web press",
    "roomClose": "CoHostService is @MainActor and calls it from its own handling of a web press",
    "onBack": "NetworkKick and NetworkPathWatch are @MainActor; it fires from the watch's events, on main",
    "logEvents": "QuestionsService is @MainActor and calls it from its own methods (the one place its list is replaced)",
    "takeClock": "QuestionsService is @MainActor and reads it in setQuestions; the recorder call takes its own lock",
    # Recorder: hops to main itself before calling these.
    "onMicState": "SessionRecorder.setMicState dispatches to main before calling it",
    "onRecordingStarted": "SessionRecorder hops to main (@MainActor closure type)",
    "onRecordingEnded": "SessionRecorder awaits MainActor.run (@MainActor closure type)",
    "onSharedWindowClosed": "StageCompositor dispatches to main before calling it",
    "onScreenStoppedByUser": "StageCompositor dispatches to main before calling it",
    "handler": "NSEvent local key monitor: delivered on the main thread",
    # Callee is @MainActor or a window/control: UI events and main-queue work.
    "onChange": "SecondCamera.reevaluate runs from want/letGo/update, all called on main (R66.3)",
    "onPlaceChange": "HopProjector is @MainActor and fires it from choose(), on main",
    "onOpenChange": "RoomScreen is @MainActor; it fires this from open/close on main",
    "onOpenAsWindow": "RecordSelfViewHost is @MainActor; the bubble's button fires it on main",
    "onWindowClosed": "RecordSelfViewHost is @MainActor; windowWillClose fires it on main",
    "onAvailabilityChange": "WifiCameraModel is @MainActor; commit() is main",
    "onMerge": "WifiCameraModel hops the server's callback to main first",
    "onPhoneLeft": "WifiCameraModel is @MainActor and fires it from take(), on main",
    "onMicBlock": "WifiCameraModel hops each block to the main queue before calling it (R122)",
    "onClose": "ScreenAnnotationController: UI event",
    "onWhiteboard": "ScreenAnnotationController: UI event",
    "onOverlay": "ScreenAnnotationController: UI event",
    "onBoardPage": "ScreenAnnotationController (@MainActor): drawing events and its main run loop timer",
    "capturedFrame": "ScreenAnnotationController: read from UI",
    "onClosed": "whiteboard windows: window delegate",
    "onDone": "whiteboard window button",
    "onCancel": "start card button",
    "confirmClose": "ParticipantGridWindowController: window delegate",
    "shrinkInsteadOfMinimize": "ParticipantGridWindowController: window delegate",
    "readinessDismiss": "readiness card button",
    "readinessTryAgain": "readiness card button",
    "frameFor": "MeetingViewWindows, called from the main timer tick",
    "copyInvite": "view window button",
    "openMeetingWindow": "view window button",
    "keepFollowing": "view window button",
    "onOpen": "cues menu bar item: UI",
    "onStopForClass": "cues menu bar item: UI",
    "open": "CueCardState: UI button",
    "send": "CueCardState: UI button",
    "dismiss": "CueCardState: UI button",
    "rosterNames": "CuesController is @MainActor",
    # Zoom client is @MainActor; the SDK calls its delegates on main.
    "onSharedSoundLost": "ZoomMeetingSDKClient is @MainActor; called only from its own methods",
    "onJoined": "ZoomMeetingSDKClient (@MainActor): meeting-status delegate",
    "onReconnecting": "ZoomMeetingSDKClient.onMeetingStatusChange, the same main-thread SDK callback as onJoined; must run before the old connection is let go",
    "onMyVideoStatus": "ZoomMeetingSDKClient (@MainActor): SDK delegate",
    "onMyVideoAtJoin": "ZoomMeetingSDKClient (@MainActor): Task { @MainActor }",
    "onReaction": "ZoomMeetingSDKClient room events (@MainActor): SDK delegate",
    # Providers the coordinator lends to @MainActor helpers (ZoomRecordingSettingsStore, ZoomCredentials, MeetingsDirectory).
    "access": "ZoomRecordingSettingsStore is @MainActor",
    "includeMeetingAudio": "ZoomRecordingSettingsStore is @MainActor",
    "keys": "ZoomCredentials is @MainActor",
    "prefersSignIn": "ZoomCredentials is @MainActor",
    "service": "MeetingsDirectory is @MainActor",
    "unavailableText": "MeetingsDirectory is @MainActor",
    "prepare": "MeetingsDirectory is @MainActor",
    # Thread-safe by design: runs on a worker and touches only lock-guarded state.
    "onPicture": "calls the nonisolated WifiCameraModel.offer on the decoder queue; lock-guarded state only",
}
HOP = re.compile(r"DispatchQueue\.main|Task\s*(?:\.\w+)?\s*\{\s*@MainActor|MainActor\.run")
REACH = re.compile(r"\bself\b")
ONLY_LOG = re.compile(r"^\s*(?:\[[^\]]*\]\s*)?(?:\w+\s+in\s+)?(?:\$0|\w+)?\s*(?:self\?*\.)?log\(")
ASSIGN = re.compile(r"(?<![\w.])(?:[\w.?]+)\.(\w+)\s*=\s*\{")
LABEL = re.compile(r"\b(\w+):\s*\{")

def strip_comments(text: str) -> str:
    return re.sub(r"//[^\n]*", lambda m: " " * len(m.group(0)), text)

def body_at(text: str, open_idx: int) -> str:
    depth = 0
    for i in range(open_idx, len(text)):
        c = text[i]
        if c == "{": depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0: return text[open_idx + 1:i]
    return text[open_idx + 1:]

def only_logs(body: str) -> bool:
    """Every statement is a call to `log(...)` (R108: it hops by itself), with or without `self`."""
    stripped = re.sub(r"^\s*\[[^\]]*\]\s*", "", body.strip())
    stripped = re.sub(r"^\s*(?:(?:_|\w+(?:\s*,\s*\w+)*)\s+)?in\b", "", stripped).strip()
    stmts = [l.strip() for l in stripped.splitlines() if l.strip()]
    return bool(stmts) and all(re.match(r"(?:self\??\.)?log\(", l) for l in stmts)

def check(root):
    problems = []
    files = [p for p in pathlib.Path(root).rglob("*.swift")
             if p.name.startswith("CoordinatorController") and (p.parent.name != "App" or True)]
    for path in files:
        raw = path.read_text(encoding="utf-8", errors="replace")
        text = strip_comments(raw)
        for rx, kind in ((ASSIGN, "assign"), (LABEL, "label")):
            for m in rx.finditer(text):
                name = m.group(1)
                body = body_at(text, m.end() - 1)
                if not REACH.search(body):
                    continue
                if HOP.search(body) or only_logs(body) or name in MAIN_ONLY:
                    continue
                line = text.count("\n", 0, m.start()) + 1
                problems.append(f"{path}:{line}: `{name}` hands the coordinator a closure that touches self without a main-thread hop; "
                                f"read the callee, then hop (DispatchQueue.main.async {{ MainActor.assumeIsolated {{ ... }} }}) "
                                f"or add `{name}` to MAIN_ONLY in scripts/check-coordinator-callbacks.py with the reason")
    return problems

if __name__ == "__main__":
    found = check(sys.argv[1] if len(sys.argv) > 1 else "App")
    for p in found: print(p)
    sys.exit(1 if found else 0)
