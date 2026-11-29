#!/usr/bin/env python3
"""Cut every remote video element made since 344e42b (2026-11-23 07:36Z) out of
Greenroom-video.log into Tests/Fixtures/video-subscriptions/first-asks.json
(docs/specs/video-subscriptions.md E3.12, R2.7, R7.6).

Per element only: who owned it (stage, tile, or a view window's place kind), the
view's height in points when logged, the tier wished, and the timings and codes of
its requests in seconds since its `userid` (the log has whole seconds). No names,
no user ids, no other log text. VideoFirstAskReplayTests feeds them to the rules.

  scripts/extract-video-first-ask-fixtures.py [video-log] [out.json]
"""
import calendar, json, os, re, sys, time

log = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Library/Logs/Greenroom-video.log")
out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(
    os.path.dirname(__file__), "..", "Tests", "Fixtures", "video-subscriptions", "first-asks.json")

SINCE = "2026-11-23T07:36:00"
SDK_TIER = {"1": 90, "2": 180, "3": 360, "4": 720, "5": 1080}

def secs(line):
    return calendar.timegm(time.strptime(line[:19], "%Y-%m-%dT%H:%M:%S"))

def collect():
    # Every element (closed or not), in order of creation; an element's life ends at its release.
    result, live = [], {}
    for line in open(log, encoding="utf-8", errors="replace"):
        if line[:19] < SINCE:
            continue
        m = re.search(r"\bel=([0-9a-f]+)", line)
        if not m:
            continue
        el, t = m.group(1), secs(line)
        if re.search(r"\b(created|tile created|stage created)\b", line) and "selfView" not in line:
            key = re.search(r"key=(\w+)/(\w+)", line)
            owner = f"view:{key.group(1)}/{re.sub(r'[(].*', '', key.group(2))}" if key else \
                ("tile" if "tile created" in line else "stage")
            frame = re.search(r"frame=(\d+)x(\d+)", line)
            tier = re.search(r"tier=(\d+)p", line)
            e = dict(owner=owner, heightPt=int(frame.group(2)) if frame and key else None,
                     wish=int(tier.group(1)) if tier else None, resolution=[], refusals=[])
            live[el] = (t, e)
            result.append(e)
            continue
        if el not in live:
            continue
        t0, e = live[el]
        if "switched user" in line or " retired " in line or "released key" in line:
            live.pop(el)
            continue
        if "SUBSCRIBE FAIL" in line:
            e["refusals"].append([t - t0, int(re.search(r"code=(\d+)", line).group(1))])
        elif "setResolution=" in line and "subscribe" in line:
            asked = re.search(r"asked=(\d+)", line)
            if e["wish"] is None and asked:
                e["wish"] = SDK_TIER.get(asked.group(1))
            e["resolution"].append([t - t0, int(re.search(r"setResolution=(\d+)", line).group(1))])
    return result

fixtures = [e for e in collect() if e["resolution"]]
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w") as f:
    json.dump({"source": "Greenroom-video.log since 2026-11-23T07:36Z, remote elements with a setResolution",
               "units": "seconds since the element's userid (whole log seconds); codes as logged",
               "elements": fixtures}, f, indent=1)
print(f"{len(fixtures)} elements -> {out}")
