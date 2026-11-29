#!/usr/bin/env python3
"""Extract every meeting's "Meeting video:" size callbacks from the session log
into Tests/Fixtures/meeting-video/sequences.json (docs/specs/meeting-video-size.md R4).

Only the five callback kinds are kept, and for each only the sizes and the time
since that meeting's setup. No names, titles, paths or other log text. The
replay tests (Tests/MeetingVideoSizeReplayTests.swift) feed them to the state machine.

  scripts/extract-video-size-fixtures.py [session-log] [out.json]
"""
import json, os, re, sys

log = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Library/Logs/Greenroom-session.log")
out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(__file__), "..", "Tests", "Fixtures", "meeting-video", "sequences.json")

STAMP = re.compile(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d{3}))?Z Meeting video: (.*)$")
SIZE = re.compile(r"(\d+)x(\d+)@(\d+)")

def sizes(text):
    return [[int(a), int(b), int(c)] for a, b, c in SIZE.findall(text)]

def epoch_ms(stamp, ms):
    import calendar, time
    return calendar.timegm(time.strptime(stamp, "%Y-%m-%dT%H:%M:%S")) * 1000 + int(ms or 0)

meetings, cur, t0 = [], None, 0
for line in open(log, encoding="utf-8", errors="replace"):
    m = STAMP.match(line.rstrip("\n"))
    if not m:
        continue
    stamp, ms, text = m.groups()
    now = epoch_ms(stamp, ms)
    ev = None
    if text.startswith("the SDK set up our video source"):
        offered, _, sug = text.partition("; suggested ")
        cur = {"at": stamp[:16] + "Z", "events": []}
        meetings.append(cur)
        t0 = now
        ev = {"kind": "setup", "sizes": sizes(offered.split("Offered:")[1]), "suggested": sizes(sug)[0]}
    elif cur is None:
        continue
    elif text.startswith("the SDK changed its offered sizes"):
        offered, _, sug = text.partition("; suggested ")
        s = sizes(sug)
        ev = {"kind": "change", "sizes": sizes(offered), "suggested": s[0] if s else None}
    elif text.startswith("start sending"):
        ev = {"kind": "start"}
    elif text == "stop sending.":
        ev = {"kind": "stop"}
    elif text == "the SDK let go of our video source.":
        ev = {"kind": "uninit"}
    if ev:
        ev["t"] = now - t0
        cur["events"].append(ev)

for i, mt in enumerate(meetings):
    mt["id"] = "m%03d" % (i + 1)
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w") as f:
    json.dump({"meetings": meetings}, f, indent=None, separators=(",", ":"))
    f.write("\n")
print("%d meetings, %d events -> %s" % (len(meetings), sum(len(m["events"]) for m in meetings), out))
