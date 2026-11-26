#!/usr/bin/env python3
"""Tabulate SUBSCRIBE FAIL lines in Greenroom-video.log against what preceded them."""
import re, sys
from datetime import datetime

path = sys.argv[1]
mode = sys.argv[2] if len(sys.argv) > 2 else "fails"

def ts(s): return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ")

reqs = []      # (t, kind, owner, user, el, tier, setres, line_no)
live = {}      # handle -> (owner, user)
fails = []
meeting = 0
elements = []  # post-fix element table rows

def handle(owner, el, key):
    return el or ("key:" + key if key else "owner:" + owner)

for no, raw in enumerate(open(path, encoding="utf-8", errors="replace"), 1):
    m = re.match(r"(\S+Z) (.*)", raw.rstrip("\n"))
    if not m: continue
    t, body = ts(m.group(1)), m.group(2)
    if body.startswith("video container adopted"):
        meeting += 1; live.clear(); continue
    el = (re.search(r"\bel=([0-9a-f]+)", body) or [None, None])[1]
    user = (re.search(r"\buser=(\d+)", body) or [None, None])[1]
    key = (re.search(r"\bkey=(\S+)", body) or [None, None])[1]
    om = re.search(r"owner=(\w+)", body)
    owner = ("tile" if om[1] == "gridTile" else om[1]) if om else "view " + key if body.startswith("View window:") and key else \
            "stage" if " stage" in " " + body[:12] or body.startswith("stage") else \
            "tile" if body.startswith("tile") or "gridTile" in body else "other"
    tier = (re.search(r"tier=(\d+)p", body) or re.search(r"asked=(\d)", body) or [None, None])[1]
    if tier and len(tier) == 1:
        tier = {"1": "90", "2": "180", "3": "360", "4": "720", "5": "1080"}[tier]
    sr = (re.search(r"setResolution=(\d+)", body) or [None, None])[1]
    frame = (re.search(r"frame=(\d+x\d+)", body) or [None, None])[1]
    kind = None
    if "SUBSCRIBE FAIL" in body:
        code = re.search(r"code=(\d+)", body)[1]
        repeat = "same refusal again" in body
        h = handle(owner, el, key)
        # the request this refusal answers: last request on the same element (or slot)
        mine = [r for r in reqs if (r[4] == el if el else (r[2] == owner and r[3] == user))]
        last = mine[-1] if mine else None
        before = [r for r in reqs if last and r[0] <= last[0] and r is not last]
        app_prev = before[-1] if before else None
        same_user = [r for r in before if r[3] == user]
        cont = (re.search(r"containerElements=(\d+)", body) or [None, None])[1]
        others = (re.search(r"others=(.*?)( - |$| dataType)", body) or [None, None])[1]
        fails.append(dict(t=t, code=code, owner=owner, user=user, el=el or "-", repeat=repeat,
                          last=last, app_prev=app_prev, same_user=same_user[-1] if same_user else None,
                          live=len(live), cont=cont, others=others, meeting=meeting))
        continue
    if re.search(r"\bcreated\b", body) and "FAILED" not in body: kind = "create(userid)"
    elif "already subscribed by userid" in body: kind = None
    elif "subscribed by userid" in body or "implicit subscribe" in body: kind = "setResolution"
    elif "switched user" in body: kind = "switch userid"
    elif re.search(r"(subscribed key=|stage subscribe|tile subscribe|re-subscribed|subscribe=\d)", body): kind = "subscribe(explicit)"
    elif "setResolution retry" in body or "setResolution failed" in body or "step=setResolution" in body: kind = "setResolution(retry)"
    elif re.search(r"\b(retired|released)\b", body) and "elements released" not in body: kind = "unsubscribe"
    if kind:
        reqs.append((t, kind, owner, user, el, tier, sr, no))
        h = handle(owner, el, key)
        if kind == "create(userid)": live[h] = (owner, user)
        if kind == "unsubscribe": live.pop(h, None)
        if kind == "create(userid)" and t >= ts("2026-11-23T07:36:00Z"):
            elements.append(dict(t=t, owner=owner, user=user, el=el, tier=tier, frame=frame, dt=(re.search(r"dataType=(\d)", body) or [None, None])[1]))
        if kind == "setResolution" and t >= ts("2026-11-23T07:36:00Z"):
            for e in reversed(elements):
                if e["el"] == el: e.update(sr=sr, srt=t, tier=e["tier"] or tier); break

def gap(a, b): return "%ds" % (a - b).total_seconds() if a and b else "-"

if mode == "fails":
    print("| # | time (Z) | owner | user | refused request | tier | gap req→fail | prev app-wide req (gap) | prev same-user req (gap) | live els | others |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for i, f in enumerate(fails, 1):
        if f["repeat"]: continue
        L, A, U = f["last"], f["app_prev"], f["same_user"]
        req = (L[1] + (" sr=" + L[6] if L and L[6] else "")) if L else "?"
        print("| %d | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            i, f["t"].strftime("%m-%d %H:%M:%S"), f["owner"], f["user"], req, (L[5] or "-") if L else "-",
            gap(f["t"], L[0]) if L else "-",
            "%s %s (%s)" % (A[2], A[1], gap(L[0], A[0])) if A else "-",
            "%s %s (%s)" % (U[2], U[1], gap(L[0], U[0])) if U else "-",
            f["live"] if f["cont"] is None else "%d (container %s)" % (f["live"], f["cont"]),
            (f["others"] or "-").strip()))
    n = [f for f in fails if not f["repeat"]]
    print("\ncounted refusals:", len(n), "repeats:", len(fails) - len(n), "codes:", sorted(set(f["code"] for f in fails)))
else:
    failed_els = {f["el"] for f in fails}
    print("| time (Z) | owner | user | el | tier | frame (pt) | dataType at make | setResolution | refused (code 7) |")
    print("|---|---|---|---|---|---|---|---|---|")
    for e in elements:
        print("| %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (e["t"].strftime("%m-%d %H:%M:%S"), e["owner"], e["user"], e["el"],
              e["tier"] or "-", e["frame"] or "-", e["dt"] or "-", e.get("sr", "-"), "yes" if e["el"] in failed_els else "no"))
