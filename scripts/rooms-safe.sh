#!/bin/bash
# The only way to run the scripts that empty a fixed folder under the Mac's temporary folder: it gives each
# one a temporary folder inside this workspace, so another workspace's run is never touched.
# Usage: scripts/rooms-safe.sh crash-test [outdir]
#        scripts/rooms-safe.sh measure-layers [seconds] [outdir]
#        scripts/rooms-safe.sh render <name> [outdir]
# An outdir must be under .build/tmp or .build/shots. Anything else is refused.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT"
no() { echo "rooms-safe: refused: $1" >&2; exit 2; }

# Prints the absolute form of an output folder, or fails.
inside() {
  case "$1" in *..*) no "a path with '..': $1";; esac
  local p="$1"; case "$p" in /*) ;; *) p="$ROOT/$p";; esac
  case "$p" in "$ROOT/.build/tmp/"?*|"$ROOT/.build/shots/"?*) ;; *) no "not under .build/tmp or .build/shots: $1";; esac
  # A link inside must not lead out.
  local q="$p"; while [ ! -e "$q" ] && [ ! -L "$q" ]; do q="$(dirname "$q")"; done
  [ -L "$q" ] && no "a symbolic link: $q"
  [ -d "$q" ] || q="$(dirname "$q")"
  case "$(cd "$q" && pwd -P)/" in "$ROOT/"*) ;; *) no "leads outside this workspace: $1";; esac
  printf '%s' "$p"
}

what="${1:-}"; [ $# -gt 0 ] && shift
args=()
case "$what" in
  crash-test)
    [ $# -le 1 ] || no "too many arguments"
    script="scripts/crash-test.sh"
    if [ $# = 1 ]; then out="$(inside "$1")"; args=("$out"); fi ;;
  measure-layers)
    [ $# -le 2 ] || no "too many arguments"
    script="scripts/measure-layers.sh"
    if [ $# -ge 1 ]; then case "$1" in ""|*[!0-9]*) no "seconds must be a number: $1";; esac; args=("$1"); fi
    if [ $# = 2 ]; then out="$(inside "$2")"; args+=("$out"); fi ;;
  render)
    [ $# -ge 1 ] && [ $# -le 2 ] || no "render needs a name and at most one output folder"
    case "$1" in ""|lib|all|*[!a-z0-9-]*) no "not a render: $1";; esac
    script="scripts/render/$1.sh"
    [ -f "$script" ] || no "no such render: $1"
    if [ $# = 2 ]; then out="$(inside "$2")"; args=("$out"); fi ;;
  *) no "only crash-test, measure-layers and render <name> run here (got '${what}')" ;;
esac

mkdir -p .build/tmp/safe
[ "$(cd .build/tmp/safe && pwd -P)" = "$ROOT/.build/tmp/safe" ] || no ".build/tmp leads outside this workspace"
export TMPDIR="$ROOT/.build/tmp/safe/"
# Two renders take their recordings folder from these, else from /tmp.
export P6_ROOT="${TMPDIR}render-recs" RENDER_ROOT="${TMPDIR}render-recs"
exec bash "$script" ${args[@]+"${args[@]}"}
