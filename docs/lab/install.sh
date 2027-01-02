#!/bin/sh
# Greenroom Lab: installs grlab (the tester-device agent) and GreenroomLabHelper.app on this Mac.
#
#   curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh
#
# Instructions: https://sibhimanyu.github.io/greenroom/lab/
#
# Read it first if you like: it is this file. It downloads grlab-macos-<version>.tar.gz from the GitHub release
# lab-agent-v<version> of Sibhimanyu/greenroom, checks its SHA-256, puts
#     /usr/local/bin/grlab
#     /usr/local/libexec/greenroomlab/GreenroomLabHelper.app
# in place, then runs `grlab install`, which writes and loads the two launch jobs (the agent listens on the normal
# network and announces itself with Bonjour; no interface setup). Running it again upgrades:
# the jobs are stopped, the files replaced, the jobs started. A setup window then opens on this Mac for the
# permissions and joining a lab; macOS does not let any installer grant permissions. Remove everything with `sudo grlab uninstall`.
#
# Environment (all optional):
#   GRLAB_VERSION=0.1.1      install this version instead of the newest lab-agent-v* release
#   GRLAB_TARBALL=/path.tgz  install from a local tarball (offline labs, testing); a .sha256 beside it is checked if present
#   GRLAB_NAME="Lab Mac 1"   the name shown on the lab network (default: the Mac's name)
#   GRLAB_DRY_RUN=1          print every action instead of doing it; needs no root, changes nothing
set -eu

REPO="Sibhimanyu/greenroom"
TAG_PREFIX="lab-agent-v"
BIN_DIR="/usr/local/bin"
LIB_DIR="/usr/local/libexec/greenroomlab"
BIN="$BIN_DIR/grlab"
APP="$LIB_DIR/GreenroomLabHelper.app"
DAEMON_LABEL="com.sibhimanyu.greenroom.lab.agent"
HELPER_LABEL="com.sibhimanyu.greenroom.lab.helper"
DRY="${GRLAB_DRY_RUN:-}"

say() { printf '%s\n' "$*"; }
# A numbered line is printed in two halves: `step` when the work starts, `ok` when it has finished.
OPEN=""
step() { printf '  [%s/4] %s ... ' "$1" "$2"; OPEN=1; }
ok() { printf '%s\n' "$*"; OPEN=""; }
# One plain sentence: what went wrong and what to do next.
die() {
  [ -n "$OPEN" ] && printf 'failed\n'
  printf '\n%s\n' "$*" >&2
  exit 1
}
# Runs a command, or only prints it in dry-run mode.
act() {
  if [ -n "$DRY" ]; then printf '[dry-run] %s\n' "$*"; else "$@"; fi
}
# Fetches $1 into the file $2, quietly. Returns curl's own exit code. (No --retry: with it, macOS curl can exit 0 on a 404.)
fetch() { curl -fsSL --connect-timeout 15 -o "$2" "$1" 2>/dev/null; }
# Curl codes 5, 6, 7, 28, 35, 52, 56: the network, not the file.
offline() { case "$1" in 5|6|7|28|35|52|56) return 0 ;; *) return 1 ;; esac; }
NO_NETWORK="Can't reach GitHub. Check this Mac's internet connection, then run the same command again."

[ "$(uname -s)" = "Darwin" ] || die "Greenroom Lab's agent runs on macOS only. Run this on the Mac you want to test with."
MACOS="$(sw_vers -productVersion 2>/dev/null || echo 0)"
[ "${MACOS%%.*}" -ge 14 ] || die "This Mac has macOS $MACOS and Greenroom Lab needs macOS 14 or later. Update macOS, then run the command again."
case "$(uname -m)" in
  arm64|x86_64) ;;
  *) die "This Mac's processor ($(uname -m)) is not supported. Use an Apple silicon or Intel Mac." ;;
esac
if [ -z "$DRY" ] && [ "$(id -u)" -ne 0 ]; then
  die "This needs an administrator. Run:  curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh"
fi

say ""
say "Greenroom Lab agent"
[ -n "$DRY" ] && say "Dry run: nothing will be changed."

TMP="$(mktemp -d "${TMPDIR:-/tmp}/grlab-install.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT INT TERM

# --- 1. which version ---------------------------------------------------------------------------
if [ -n "${GRLAB_TARBALL:-}" ]; then
  step 1 "Using a local package"
  [ -f "$GRLAB_TARBALL" ] || die "There is no file at GRLAB_TARBALL=$GRLAB_TARBALL. Check the path and run again."
  ok "$(basename "$GRLAB_TARBALL")"
else
  step 1 "Finding the newest version"
  VERSION="${GRLAB_VERSION:-}"
  if [ -z "$VERSION" ]; then
    # The site publishes the newest version as plain text (no GitHub API, so no rate limit on shared office networks).
    if fetch "https://sibhimanyu.github.io/greenroom/lab/latest" "$TMP/latest"; then
      VERSION="$(tr -d ' \r\n' <"$TMP/latest" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$')" || true
    fi
  fi
  if [ -z "$VERSION" ]; then
    # /releases (not /releases/latest) so pre-releases count. Newest first; the first matching tag wins.
    RC=0
    fetch "https://api.github.com/repos/$REPO/releases?per_page=30" "$TMP/releases.json" || RC=$?
    offline "$RC" && die "$NO_NETWORK"
    [ "$RC" -eq 0 ] || die "GitHub did not answer. Wait a few minutes, then run the same command again."
    VERSION="$(grep -o "\"tag_name\": *\"$TAG_PREFIX[^\"]*\"" "$TMP/releases.json" | head -1 | sed "s/.*\"$TAG_PREFIX\([^\"]*\)\"/\1/")" || true
    [ -n "$VERSION" ] || die "No published version was found. Try again later, or set GRLAB_VERSION=x.y.z."
  fi
  ok "$VERSION"
fi

# --- 2. download ----------------------------------------------------------------------------------
step 2 "Downloading"
if [ -n "${GRLAB_TARBALL:-}" ]; then
  TARBALL="$GRLAB_TARBALL"
  SUMFILE="$GRLAB_TARBALL.sha256"
  ok "not needed"
else
  NAME="grlab-macos-$VERSION.tar.gz"
  URL="https://github.com/$REPO/releases/download/$TAG_PREFIX$VERSION/$NAME"
  for pair in "$URL|$TMP/$NAME" "$URL.sha256|$TMP/$NAME.sha256"; do
    RC=0
    fetch "${pair%%|*}" "${pair#*|}" || RC=$?
    offline "$RC" && die "$NO_NETWORK"
    [ "$RC" -eq 0 ] || die "Version $VERSION could not be downloaded. Wait a few minutes, then run the same command again."
  done
  TARBALL="$TMP/$NAME"
  SUMFILE="$TMP/$NAME.sha256"
  ok "done"
fi

# --- 3. check it ----------------------------------------------------------------------------------
step 3 "Checking the download"
ACTUAL="$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)"
if [ -f "$SUMFILE" ]; then
  [ "$ACTUAL" = "$(cut -d' ' -f1 "$SUMFILE")" ] || die "The download is damaged (SHA-256 mismatch), so nothing was installed. Run the same command again."
fi
mkdir "$TMP/pkg"
tar -xzf "$TARBALL" -C "$TMP/pkg" 2>/dev/null || die "The download could not be unpacked, so nothing was installed. Run the same command again."
[ -x "$TMP/pkg/grlab" ] && [ -d "$TMP/pkg/GreenroomLabHelper.app" ] || die "The package is missing grlab or its helper app, so nothing was installed."
"$TMP/pkg/grlab" --version >/dev/null 2>&1 || die "This package does not run on this Mac ($(uname -m), macOS $MACOS), so nothing was installed."
if [ -f "$SUMFILE" ]; then ok "ok"; else ok "no checksum beside the local file (SHA-256 $ACTUAL)"; fi

# --- 4. place the files, write and load the launch jobs -------------------------------------------
step 4 "Installing and starting"
[ -n "$DRY" ] && ok ""
CONSOLE_UID="$(stat -f %u /dev/console 2>/dev/null || echo 501)"
# Stopping the agent would end a recording. That is for whoever is at this Mac to choose.
if [ -z "$DRY" ] && [ -x "$BIN" ] && "$BIN" record state </dev/null 2>/dev/null | grep -q '"recording": true'; then
  die "This Mac is recording. Stop the recording first (sudo grlab record stop), then run the same command again."
fi
# Stop what is running (an upgrade).
act launchctl bootout "gui/$CONSOLE_UID/$HELPER_LABEL" 2>/dev/null || true
act launchctl bootout "system/$DAEMON_LABEL" 2>/dev/null || true

FILES_FAILED="The files could not be copied. Check that this Mac has free disk space, then run the same command again."
act mkdir -p "$BIN_DIR" "$LIB_DIR" || die "$FILES_FAILED"
# Copy beside, then rename, so a running binary is never overwritten in place.
act cp "$TMP/pkg/grlab" "$BIN.new" || die "$FILES_FAILED"
act chmod 755 "$BIN.new" || die "$FILES_FAILED"
act mv -f "$BIN.new" "$BIN" || die "$FILES_FAILED"
act rm -rf "$APP" || die "$FILES_FAILED"
act ditto "$TMP/pkg/GreenroomLabHelper.app" "$APP" || die "$FILES_FAILED"
# A tarball saved from a browser carries a quarantine flag; one fetched by curl does not. Clear it either way.
act xattr -dr com.apple.quarantine "$BIN" "$APP" 2>/dev/null || true

set -- install
[ -n "${GRLAB_NAME:-}" ] && set -- "$@" --name "$GRLAB_NAME"
if [ -n "$DRY" ]; then
  say "[dry-run] $BIN $* (shown below with the packaged binary, which prints the plan and changes nothing)"
  "$TMP/pkg/grlab" "$@" --dry-run </dev/null || say "(the plan could not be printed here: see the message above)"
  say "[dry-run] launchctl kickstart gui/$CONSOLE_UID/$HELPER_LABEL"
else
  if ! "$BIN" "$@" </dev/null >"$TMP/install.log" 2>&1; then
    printf 'failed\n'; OPEN=""
    cat "$TMP/install.log" >&2
    die "The files are in place but the service did not start. Try:  sudo grlab install"
  fi
  # The helper opens the setup window; make sure it is running (it usually is already).
  launchctl kickstart "gui/$CONSOLE_UID/$HELPER_LABEL" >/dev/null 2>&1 || true
  ok "done"
fi

# --- what to do next ------------------------------------------------------------------------------
# Wait a few seconds for the helper to say what is allowed, so a Mac that is already set up is not told to do it again.
STATUS=""
if [ -z "$DRY" ]; then
  for _ in 1 2 3 4 5 6 7 8; do
    STATUS="$("$BIN" status </dev/null 2>/dev/null)" || STATUS=""
    case "$STATUS" in *"Permissions:"*) break ;; esac
    sleep 1
  done
fi
SET_UP=""
case "$STATUS" in
  *"NOT allowed (required)"*) ;;
  *"Permissions:"*) case "$STATUS" in *"Lab          none"*) ;; *"Lab          "*) SET_UP=1 ;; esac ;;
esac

say ""
say "Greenroom Lab is installed."
if [ -n "$SET_UP" ]; then
  say "This Mac is already set up and in a lab. There is nothing else to do."
elif [ "$CONSOLE_UID" = "0" ]; then
  say "Log in on this Mac: a setup window opens. It asks for the permissions, then joins your lab."
else
  say "A setup window is open on this Mac: it asks for the permissions, then joins your lab."
  say "No window? Run:  grlab setup   Or join from here:  sudo grlab join"
fi
say "Instructions: sibhimanyu.github.io/greenroom/lab   Remove any time: sudo grlab uninstall"
