#!/usr/bin/env python3
"""R103 guard: never read or replace a locked value through `withLock`'s inout.

A function kept in a generic box (LockedBox, OSAllocatedUnfairLock, Mutex) and read with `withLock { $0 }`
is wrapped once more on every read and written back; the sound handler grew thousands deep that way and
crashed the app four times (2026-12-14/15). Reads use `load()`, replacements use `store(_:)`.

Fails on:
  1. `withLock { $0 }` anywhere (a read through inout);
  2. `withLock { $0 = <value not using $0> }` (a replace through inout);
  3. any `withLock` on a box declared to hold a function type (`LockedBox<... -> ...>`).
Usage: check-locked-reads.py [root ...]   (default: App)
"""
import re, sys, pathlib

READ = re.compile(r"withLock(?:edValue)?\s*\{\s*\$0\s*\}")
ASSIGN = re.compile(r"withLock(?:edValue)?\s*\{\s*\$0\s*=(?!=)\s*([^}]*)\}")
FUNC_BOX = re.compile(r"(?:let|var)\s+(\w+)\s*=\s*(?:LockedBox|OSAllocatedUnfairLock|Mutex)<([^\n]*->[^\n]*)>\s*\(")

def strip_comment(line: str) -> str:
    i = line.find("//")
    return line if i < 0 else line[:i]

def check(roots):
    problems = []
    files = [p for r in roots for p in pathlib.Path(r).rglob("*.swift")]
    for path in files:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        code = [strip_comment(l) for l in lines]
        func_boxes = {m.group(1) for l in code for m in [FUNC_BOX.search(l)] if m}
        for n, l in enumerate(code, 1):
            if READ.search(l):
                problems.append(f"{path}:{n}: read through withLock {{ $0 }}; use load()")
            m = ASSIGN.search(l)
            if m and "$0" not in m.group(1):
                problems.append(f"{path}:{n}: replace through withLock {{ $0 = ... }}; use store(_:)")
            for box in func_boxes:
                if re.search(rf"\b{re.escape(box)}\s*\.\s*withLock\b", l):
                    problems.append(f"{path}:{n}: `{box}` holds a function; use load()/store(_:), never withLock")
    return problems

if __name__ == "__main__":
    found = check(sys.argv[1:] or ["App"])
    for p in found:
        print(p)
    sys.exit(1 if found else 0)
