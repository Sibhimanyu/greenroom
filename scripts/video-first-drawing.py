#!/usr/bin/env python3
"""Time to video for the meeting view windows, from Greenroom-video.log
(docs/specs/video-subscriptions.md R8.6).

Measured (builds with the drawing check): "first drawing" lines (pixels moved in
our own window), "presumed video" lines (data type Video and 3 s quiet, the
fallback) and "no drawing seen" lines, per window kind, new elements and warm
ones taken back apart.

Estimated (any build, for before/after): per view-window element, the time from
"created" to its last request that Zoom did not refuse: 0 s when nothing was
refused, else the "wait over" retry. A lower bound on time to video; whole seconds.

  scripts/video-first-drawing.py [video-log] [--since 2026-11-29T00:00]
"""
import calendar, re, statistics, sys, time
from collections import defaultdict

args = [a for a in sys.argv[1:] if not a.startswith("--")]
log = args[0] if args else __import__("os").path.expanduser("~/Library/Logs/Greenroom-video.log")
since = ""
if "--since" in sys.argv:
    since = sys.argv[sys.argv.index("--since") + 1]

def secs(line):
    return calendar.timegm(time.strptime(line[:19], "%Y-%m-%dT%H:%M:%S"))

def kind(key):
    return key.split("/")[0]

def summary(values):
    if not values:
        return "-"
    v = sorted(values)
    p90 = v[min(len(v) - 1, int(round(0.9 * (len(v) - 1))))]
    return f"n={len(v):3d}  median={statistics.median(v):5.2f}s  p90={p90:5.2f}s  max={v[-1]:5.2f}s"

measured = defaultdict(list)
presumed = defaultdict(list)
missing = defaultdict(int)
created, refused, estimate = {}, set(), defaultdict(list)

def finish(el):
    """An element's estimate: its last accepted request, or closed while refused."""
    e = created.pop(el, None)
    if not e:
        return
    k = kind(e["key"])
    if e["ok"] is not None:
        estimate[k + (" (refused first)" if el in refused else "")].append(float(e["ok"] - e["t0"]))
    elif el in refused:
        estimate[k + " (closed while refused)"].append(-1.0)
    refused.discard(el)

for line in open(log, encoding="utf-8", errors="replace"):
    if line[:19] < since or "View window:" not in line:
        continue
    key = re.search(r"key=(\S+)", line)
    el = re.search(r"\bel=([0-9a-f]+)", line)
    after = re.search(r"after=([\d.]+)s", line)
    reused = "reused=true" in line
    if "first drawing" in line and key and after:
        measured[(kind(key.group(1)), reused)].append(float(after.group(1)))
    elif "presumed video" in line and key and after:
        presumed[(kind(key.group(1)), reused)].append(float(after.group(1)))
    elif "no drawing seen" in line and key:
        missing[kind(key.group(1))] += 1
    # The estimate.
    if not (key and el):
        continue
    el, key, t = el.group(1), key.group(1), secs(line)
    if " created key=" in line and "selfView" not in key:
        finish(el)
        created[el] = {"t0": t, "key": key, "ok": None}
    elif el in created:
        e = created[el]
        if "SUBSCRIBE FAIL" in line:
            e["ok"] = None
            refused.add(el)
        elif "subscribed by userid" in line or "subscribed key=" in line or "wait over" in line:
            e["ok"] = t
        elif "released key=" in line or "retired key=" in line or "parked warm" in line or "switched user" in line:
            finish(el)

for el in list(created):
    finish(el)

print(f"Time to video, {log}" + (f" since {since}" if since else ""))
print("\nMeasured: created (or taken back warm) -> first drawing (pixels)")
if not measured:
    print("  none yet (needs a build with the drawing check and a meeting)")
for (k, r), v in sorted(measured.items()):
    print(f"  {k:16s} {'warm' if r else 'new ':4s}  {summary(v)}")
if presumed:
    print("\nFallback: created -> presumed video (data type Video, 3 s quiet)")
    for (k, r), v in sorted(presumed.items()):
        print(f"  {k:22s} {'warm' if r else 'new ':4s}  {summary(v)}")
if missing:
    print("\nNo drawing seen in a whole run of samples: " + ", ".join(f"{k} {n}" for k, n in sorted(missing.items())))
print("\nEstimated: created -> last request Zoom did not refuse (whole seconds, a lower bound)")
for k, v in sorted(estimate.items()):
    if k.endswith("(closed while refused)"):
        print(f"  {k:38s} n={len(v):3d}  (closed before any request went through)")
    else:
        print(f"  {k:38s} {summary(v)}")
